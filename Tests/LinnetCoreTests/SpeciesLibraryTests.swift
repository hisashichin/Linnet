import Foundation
import XCTest
@testable import LinnetCore

final class SpeciesLibraryTests: XCTestCase, @unchecked Sendable {
    func testPhotoSelectionIDsUseBrowsePredicatesAndStableOrder() async throws {
        try await withEditingFixture { f in
            for person in [nil, f.h.fields.photographerPersonID, f.w.fields.photographerPersonID] {
                for sort in [PhotoSortField.captured, .imported, .rating, .priority] {
                    var filter = PhotoBrowseFilter(); filter.personID = person; filter.sort = sort
                    let page = try await f.store.browsePhotos(filter, limit: 500)
                    let ids = try await f.store.photoIDs(matching: filter)
                    XCTAssertEqual(ids, page.photos.map(\.id))
                    let metadata = try await f.store.photos(ids: Set(ids))
                    XCTAssertEqual(Set(metadata.map(\.id)), Set(ids))
                    // The days are those of every match, loaded or not.
                    let days = try await f.store.photoCountsByCaptureDay(filter)
                    XCTAssertEqual(days, Dictionary(page.photos.compactMap { ($0.fields.correctedCaptureLocal ?? $0.fields.captureLocal).map { (String($0.prefix(10)), 1) } }, uniquingKeysWith: +))
                }
            }
            var filter = PhotoBrowseFilter(); filter.mediaRole = .personal
            let ids = try await f.store.photoIDs(matching: filter, relativePaths: [f.h.fields.relativePath])
            XCTAssertEqual(ids, [f.h.id])
            filter.search = "missing photograph"
            let none = try await f.store.photoIDs(matching: filter)
            XCTAssertTrue(none.isEmpty)
        }
    }

    func testCoverSetThenResetStillInvalidatesOriginalEmptyCoverStamp() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.h, f.w])
            let initial = try await f.store.speciesDetail(taxonID: f.a.id)
            try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.h.id, expectedCoverStamp: initial.coverStamp)
            let chosen = try await f.store.speciesDetail(taxonID: f.a.id)
            try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: nil, expectedCoverStamp: chosen.coverStamp)
            do { try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.w.id, expectedCoverStamp: initial.coverStamp); XCTFail("An intervening cover cycle must remain detectable") } catch PhotoEditingError.stale { }
        }
    }

    func testUnionDeduplicatesTaxonAndMultipleObserversWithoutJoinMultiplication() async throws {
        try await withEditingFixture { f in
            let h = f.h.fields.photographerPersonID!; let w = f.w.fields.photographerPersonID!
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.h, f.w])
            edit.taxa = [.identify(f.a.id, .candidate)]; try await f.apply(edit, to: [f.reference])
            var observation = ObservationFields(observedOn: "2025-01-01"); observation.taxonID = f.a.id; observation.identificationStatus = .confirmed
            _ = try await f.store.createObservation(observation, observerIDs: [h, w])
            observation.observedOn = "2026-02-01"; _ = try await f.store.createObservation(observation, observerIDs: [w])
            observation.count = .exact(0); _ = try await f.store.createObservation(observation, observerIDs: [h])
            observation.count = .unknown; observation.rawCount = "X"; observation.identificationStatus = .candidate
            _ = try await f.store.createObservation(observation, observerIDs: [h])
            _ = try await f.store.createTaxon(f.a.fields) // Same name is not sufficient to merge identities.
            let page = try await f.store.speciesLibrary(); XCTAssertEqual(page.total, 3)
            let entry = try XCTUnwrap(page.entries.first { $0.id == f.a.id })
            XCTAssertEqual(entry.observationCount, 2); XCTAssertEqual(entry.personalPhotoCount, 2); XCTAssertEqual(entry.referencePhotoCount, 1)
            XCTAssertEqual(entry.firstObservedOn, "2025-01-01"); XCTAssertEqual(entry.lastObservedOn, "2026-02-01")
            var filter = SpeciesFilter(); filter.personID = h
            let hp = try await f.store.speciesLibrary(filter); XCTAssertEqual(hp.total, 1)
            XCTAssertEqual(hp.entries[0].observationCount, 1); XCTAssertEqual(hp.entries[0].personalPhotoCount, 1); XCTAssertEqual(hp.entries[0].referencePhotoCount, 0)
            filter.personID = w; let wp = try await f.store.speciesLibrary(filter)
            XCTAssertEqual(wp.entries.first { $0.id == f.a.id }?.observationCount, 2)
            let allSummary = try await f.store.observationSummary(); let hcSummary = try await f.store.observationSummary(personID: h)
            let wcSummary = try await f.store.observationSummary(personID: w)
            XCTAssertEqual(allSummary.observedSpeciesCount, 2); XCTAssertEqual(hcSummary.observedSpeciesCount, 1); XCTAssertEqual(wcSummary.observedSpeciesCount, 2)
        }
    }

    func testCandidateAndReferenceNeverClaimPersonalPhotographyOrCover() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .candidate)]; try await f.apply(edit, to: [f.h, f.reference])
            var filter = SpeciesFilter(); filter.photographedOnly = true
            let page = try await f.store.speciesLibrary(filter); XCTAssertEqual(page.total, 0)
            let detail = try await f.store.speciesDetail(taxonID: f.a.id)
            XCTAssertNil(detail.entry.coverPhotoID); XCTAssertEqual(detail.entry.personalPhotoCount, 0)
            XCTAssertEqual(detail.personalPhotos.total, 1); XCTAssertEqual(detail.referencePhotos.total, 1)
            XCTAssertTrue(detail.confirmedPersonalPhotoIDs.isEmpty)
            do { _ = try await f.store.speciesDetail(taxonID: f.a.id, personID: f.h.fields.photographerPersonID); XCTFail("Unconfirmed personal photo must not count as photographed") } catch AtlasDataError.recordNotFound { }
        }
    }

    func testExplicitCoverAndPersonFallbackResetAndStaleProtection() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.h, f.w])
            edit = PhotoEdit(); edit.rating = .set(5); edit.featured = .set(true); try await f.apply(edit, to: [f.h])
            var detail = try await f.store.speciesDetail(taxonID: f.a.id)
            XCTAssertEqual(detail.entry.coverPhotoID, f.h.id); let originalStamp = detail.coverStamp
            try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.w.id, expectedCoverStamp: originalStamp)
            detail = try await f.store.speciesDetail(taxonID: f.a.id); XCTAssertEqual(detail.entry.coverPhotoID, f.w.id); XCTAssertEqual(detail.explicitCoverPhotoID, f.w.id)
            let personal = try await f.store.speciesDetail(taxonID: f.a.id, personID: f.h.fields.photographerPersonID)
            XCTAssertEqual(personal.entry.coverPhotoID, f.h.id)
            do { try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.h.id, expectedCoverStamp: originalStamp); XCTFail("Old cover stamp must fail") } catch PhotoEditingError.stale { }
            try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: nil, expectedCoverStamp: detail.coverStamp)
            detail = try await f.store.speciesDetail(taxonID: f.a.id); XCTAssertEqual(detail.entry.coverPhotoID, f.h.id); XCTAssertNil(detail.explicitCoverPhotoID)
            let links = try await f.store.photoTaxa(); XCTAssertEqual(links.filter(\.fields.isRepresentative).count, 0)
        }
    }

    func testCandidateDowngradeAndRemovalClearExplicitCoverAndInvalidateEditor() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.h])
            let tokens = try await f.tokens([f.h])
            var detail = try await f.store.speciesDetail(taxonID: f.a.id)
            try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.h.id, expectedCoverStamp: detail.coverStamp)
            edit = PhotoEdit(); edit.featured = .set(true)
            do { _ = try await f.store.editPhotos(tokens, edit: edit); XCTFail("Cover revision change must invalidate old editor") } catch PhotoEditingError.stale { }
            edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .candidate)]; try await f.apply(edit, to: [f.h])
            detail = try await f.store.speciesDetail(taxonID: f.a.id); XCTAssertNil(detail.entry.coverPhotoID); XCTAssertNil(detail.explicitCoverPhotoID)
            edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.h])
            try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.h.id, expectedCoverStamp: detail.coverStamp)
            edit.taxa = [.remove(f.a.id)]; try await f.apply(edit, to: [f.h])
            detail = try await f.store.speciesDetail(taxonID: f.a.id); XCTAssertNil(detail.entry.coverPhotoID); XCTAssertNil(detail.explicitCoverPhotoID)
        }
    }

    func testExternalPendingAndCandidateCoversRejectedByServiceAndDatabase() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.reference])
            let detail = try await f.store.speciesDetail(taxonID: f.a.id)
            do { try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.reference.id, expectedCoverStamp: detail.coverStamp); XCTFail("External cover must fail") } catch PhotoEditingError.invalid { }
            let db = try SQLiteConnection(url: f.root.appendingPathComponent("atlas.sqlite")); defer { try? db.close() }
            XCTAssertThrowsError(try db.execute("UPDATE photo_taxa SET is_representative=1 WHERE photo_id=?", [.text(f.reference.id.uuidString)]))
            edit.taxa = [.identify(f.a.id, .candidate)]; try await f.apply(edit, to: [f.h])
            do { try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.h.id, expectedCoverStamp: detail.coverStamp); XCTFail("Candidate cover must fail") } catch PhotoEditingError.invalid { }
            var pending = f.h.fields; pending.fileState = .pending; pending.sha256 = String(repeating: "d", count: 64); pending.relativePath = "Photos/TEST_PENDING.jpg"; pending.storedFilename = "TEST_PENDING.jpg"
            let photo = try await f.store.createPhotoRecord(pending)
            var cover = PhotoTaxonFields(photoID: photo.id, taxonID: f.a.id, status: .confirmed); cover.isRepresentative = true
            do { _ = try await f.store.associatePhotoWithTaxon(cover); XCTFail("Pending cover must fail") } catch AtlasDataError.invalidRelationship { }
        }
    }

    func testBrowseFiltersPaginationAndLiteralUnicodeSearchPreserveIdentity() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.rating = .set(5); edit.featured = .set(true); edit.personalRepresentative = .set(true)
            edit.title = .set("[TEST FIXTURE] 中文 ' OR 1=1 --"); edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.h])
            var filter = PhotoBrowseFilter(); filter.search = "' OR 1=1 --"
            var page = try await f.store.browsePhotos(filter); XCTAssertEqual(page.photos.map(\.id), [f.h.id])
            filter = PhotoBrowseFilter(); filter.search = "テスト甲"; page = try await f.store.browsePhotos(filter); XCTAssertEqual(page.total, 1)
            filter.search = ""; filter.featuredOnly = true; filter.minimumRating = 5; filter.identificationStatus = .confirmed; filter.taxonID = f.a.id; filter.personalRepresentativesOnly = true
            page = try await f.store.browsePhotos(filter); XCTAssertEqual(page.total, 1)
            filter.personID = f.w.fields.photographerPersonID; page = try await f.store.browsePhotos(filter); XCTAssertEqual(page.total, 0)
            filter = PhotoBrowseFilter(); filter.mediaRole = .externalReference; page = try await f.store.browsePhotos(filter); XCTAssertEqual(page.photos.map(\.id), [f.reference.id])
            _ = try await f.store.browsePhotos(limit: 10_000); do { _ = try await f.store.browsePhotos(limit: 10_001); XCTFail() } catch { }
            let first = try await f.store.browsePhotos(limit: 2); let second = try await f.store.browsePhotos(limit: 2, offset: 2)
            XCTAssertEqual(first.total, 3); XCTAssertEqual(Set((first.photos + second.photos).map(\.id)).count, 3)
        }
    }

    func testSpeciesLanguageAliasSearchAndRankNeverInventOrMergeTaxonomy() async throws {
        try await withEditingFixture { f in
            _ = try await f.store.createTaxonName(TaxonNameFields(taxonID: f.a.id, name: "TEST FIXTURE alias", language: "en", kind: .synonym, source: "test"))
            var filter = SpeciesFilter(); filter.search = "fixture alias"
            let page = try await f.store.speciesLibrary(filter); XCTAssertEqual(page.entries.map(\.id), [f.a.id])
            let detail = try await f.store.speciesDetail(taxonID: f.a.id); XCTAssertEqual(detail.names.count, 1)
            XCTAssertEqual(f.a.fields.displayName(preferredLanguages: [.japanese, .chinese]), "テスト甲")
            var fields = TaxonFields(scientificName: "TEST FIXTURE genus"); fields.rank = .genus
            let genus = try await f.store.createTaxon(fields)
            var observation = ObservationFields(observedOn: "2026-01-02"); observation.taxonID = genus.id; observation.identificationStatus = .confirmed
            _ = try await f.store.createObservation(observation, observerIDs: [f.h.fields.photographerPersonID!])
            let summary = try await f.store.observationSummary(); XCTAssertEqual(summary.observedSpeciesCount, 1) // Existing fixture beta only.
        }
    }

    func testSpeciesHistoryPagedWithObserversLocationsAndDateOnlyFirstOccurrence() async throws {
        try await withEditingFixture { f in
            let location = try await f.store.createLocation(LocationFields(name: "TEST FIXTURE private location"))
            for day in 1...25 {
                var fields = ObservationFields(observedOn: String(format: "2026-01-%02d", day)); fields.taxonID = f.a.id
                fields.identificationStatus = .confirmed; fields.locationID = location.id
                _ = try await f.store.createObservation(fields, observerIDs: [f.h.fields.photographerPersonID!, f.w.fields.photographerPersonID!])
            }
            let detail = try await f.store.speciesDetail(taxonID: f.a.id, personID: f.h.fields.photographerPersonID)
            XCTAssertEqual(detail.entry.observationCount, 25); XCTAssertEqual(detail.entry.firstObservedOn, "2026-01-01"); XCTAssertEqual(detail.entry.lastObservedOn, "2026-01-25")
            XCTAssertEqual(detail.observations.total, 25); XCTAssertEqual(detail.observations.entries.count, 20)
            XCTAssertEqual(detail.observations.entries[0].observers.count, 2); XCTAssertEqual(detail.observations.entries[0].location?.id, location.id)
            XCTAssertNil(detail.observations.entries[0].observation.fields.observedTime)
            var filter = ObservationJournalFilter(); filter.taxonID = f.a.id
            let rest = try await f.store.observationJournal(filter, limit: 20, offset: 20); XCTAssertEqual(rest.entries.count, 5)
        }
    }

    func testTaxonEditKeepsUUIDAndMappingAndRejectsStaleSave() async throws {
        try await withEditingFixture { f in
            var mapping = TaxonMappingFields(source: .ebird, originalScientificName: "TEST FIXTURE source alpha"); mapping.status = .confirmed; mapping.taxonID = f.a.id
            let savedMapping = try await f.store.createTaxonMapping(mapping)
            var fields = f.a.fields; fields.chineseName = "测试修改"; fields.lineage.family = "TEST FIXTURE family"
            let saved = try await f.store.saveTaxon(fields, id: f.a.id, expectedRevision: f.a.metadata.revision)
            XCTAssertEqual(saved.id, f.a.id); XCTAssertEqual(saved.metadata.createdAt, f.a.metadata.createdAt); XCTAssertEqual(saved.metadata.revision, 2)
            do { _ = try await f.store.saveTaxon(f.a.fields, id: f.a.id, expectedRevision: 1); XCTFail("Stale taxon edit must fail") } catch PhotoEditingError.stale { }
            let mappings = try await f.store.taxonMappings(); XCTAssertEqual(mappings, [savedMapping])
            let detail = try await f.store.speciesDetail(taxonID: f.a.id); XCTAssertEqual(detail.entry.taxon, saved)
        }
    }
}
