import Foundation
import XCTest
@testable import NatureAtlasCore

/// Generated JPEGs, deliberately fictional taxa and observations; no personal wildlife claims.
final class PhotoEditingTests: XCTestCase, @unchecked Sendable {
    func testOriginalAssociationAPIRevivesSoftDeletedIdentityAndSynchronizesStatus() async throws {
        try await withEditingFixture { f in
            let link = try await f.store.associatePhotoWithTaxon(PhotoTaxonFields(photoID: f.h.id, taxonID: f.a.id, status: .confirmed))
            let linked = try await f.store.photoDetail(id: f.h.id); XCTAssertEqual(linked.photo.fields.identificationStatus, .confirmed)
            var edit = PhotoEdit(); edit.taxa = [.remove(f.a.id)]; try await f.apply(edit, to: [f.h])
            let revived = try await f.store.associatePhotoWithTaxon(link.fields)
            XCTAssertEqual(revived.id, link.id); XCTAssertEqual(revived.metadata.revision, 3)
            let after = try await f.store.photoDetail(id: f.h.id); XCTAssertEqual(after.photo.fields.identificationStatus, .confirmed)
        }
    }

    func testANonBirdWorkLeavesTheWorksToIdentifyUntilItIsGivenASpecies() async throws {
        try await withEditingFixture { f in
            func unidentified() async throws -> Set<UUID> { Set(try await f.store.inbox(.unidentifiedPhotos).entries.compactMap(\.photoID)) }
            let before = try await unidentified()
            XCTAssertTrue(before.contains(f.h.id))
            var edit = PhotoEdit(); edit.nonBird = .set(true); try await f.apply(edit, to: [f.h])
            var detail = try await f.store.photoDetail(id: f.h.id)
            XCTAssertTrue(detail.isNonBird); XCTAssertEqual(detail.photo.fields.identificationStatus, .unidentified)
            let marked = try await unidentified()
            XCTAssertEqual(marked, before.subtracting([f.h.id]), "only the marked work leaves")
            edit = PhotoEdit(); edit.nonBird = .set(false); try await f.apply(edit, to: [f.h])
            let unmarked = try await unidentified()
            XCTAssertEqual(unmarked, before, "taking the mark back returns it")
            edit = PhotoEdit(); edit.nonBird = .set(true); try await f.apply(edit, to: [f.h])
            edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.h])
            detail = try await f.store.photoDetail(id: f.h.id)
            XCTAssertFalse(detail.isNonBird, "a species given to it means it is a bird after all")
        }
    }

    func testMultipleTaxaAndCandidateConfirmedUnidentifiedTransitions() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .candidate), .identify(f.b.id, .candidate)]
            try await f.apply(edit, to: [f.h])
            var detail = try await f.store.photoDetail(id: f.h.id)
            XCTAssertEqual(detail.taxa.count, 2); XCTAssertEqual(detail.photo.fields.identificationStatus, .candidate)
            edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.h])
            detail = try await f.store.photoDetail(id: f.h.id)
            XCTAssertEqual(detail.taxa.count, 2); XCTAssertEqual(detail.photo.fields.identificationStatus, .confirmed)
            edit.taxa = [.remove(f.a.id)]; try await f.apply(edit, to: [f.h])
            detail = try await f.store.photoDetail(id: f.h.id); XCTAssertEqual(detail.photo.fields.identificationStatus, .candidate)
            edit.taxa = [.remove(f.b.id)]; try await f.apply(edit, to: [f.h])
            detail = try await f.store.photoDetail(id: f.h.id); XCTAssertEqual(detail.photo.fields.identificationStatus, .unidentified)
            XCTAssertTrue(detail.taxa.isEmpty)
        }
    }

    /// Changing a photo's species puts the new one in place of what was there; adding keeps it. Either can be taken back whole.
    func testChangingTheSpeciesReplacesAndAddingKeeps() async throws {
        try await withEditingFixture { f in
            func species() async throws -> Set<UUID> { Set(try await f.store.photoDetail(id: f.h.id).taxa.map(\.taxon.id)) }
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; try await f.apply(edit, to: [f.h])
            let added = try await f.store.identifyPhotos(f.tokens([f.h]), as: f.b.id, keepingOthers: true)
            var now = try await species(); XCTAssertEqual(now, [f.a.id, f.b.id])
            try await f.store.undoIdentification(added)
            now = try await species(); XCTAssertEqual(now, [f.a.id])

            let stamp = try await f.store.speciesDetail(taxonID: f.a.id).coverStamp
            try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.h.id, expectedCoverStamp: stamp)
            edit = PhotoEdit(); edit.nonBird = .set(true); try await f.apply(edit, to: [f.w])
            let changed = try await f.store.identifyPhotos(f.tokens([f.h, f.w]), as: f.b.id, keepingOthers: false)
            XCTAssertEqual(changed.count, 2)
            var detail = try await f.store.photoDetail(id: f.h.id)
            XCTAssertEqual(detail.taxa.map(\.taxon.id), [f.b.id], "the species it was is no longer on the photo")
            XCTAssertEqual(detail.photo.fields.identificationStatus, .confirmed)
            detail = try await f.store.photoDetail(id: f.w.id); XCTAssertFalse(detail.isNonBird)

            try await f.store.undoIdentification(changed)
            detail = try await f.store.photoDetail(id: f.h.id)
            XCTAssertEqual(detail.taxa.map(\.taxon.id), [f.a.id]); XCTAssertTrue(detail.taxa[0].link.fields.isRepresentative, "the cover comes back with it")
            detail = try await f.store.photoDetail(id: f.w.id)
            XCTAssertTrue(detail.taxa.isEmpty); XCTAssertTrue(detail.isNonBird); XCTAssertEqual(detail.photo.fields.identificationStatus, .unidentified)

            let again = try await f.store.identifyPhotos(f.tokens([f.h]), as: f.b.id, keepingOthers: false)
            edit = PhotoEdit(); edit.rating = .set(4); try await f.apply(edit, to: [f.h])
            do { try await f.store.undoIdentification(again); XCTFail("undone over a later change") } catch { }
        }
    }

    func testBatchMetadataPreservesEachPhotographerOriginalEXIFAndEveryFileByte() async throws {
        try await withEditingFixture { f in
            let before = try await f.fileBytes()
            var edit = PhotoEdit(); edit.rating = .set(5); edit.featured = .set(true)
            edit.title = .set("[TEST FIXTURE] 中文 / 日本語 🐦 ' ; DROP TABLE photos; --")
            edit.description = .set("[TEST FIXTURE] line one\nline two")
            edit.taxa = [.identify(f.a.id, .confirmed)]
            try await f.apply(edit, to: [f.h, f.w])
            let h = try await f.store.photoDetail(id: f.h.id).photo
            let w = try await f.store.photoDetail(id: f.w.id).photo
            XCTAssertEqual(h.fields.photographerPersonID, f.h.fields.photographerPersonID)
            XCTAssertEqual(w.fields.photographerPersonID, f.w.fields.photographerPersonID)
            XCTAssertEqual(h.fields.title, edit.title.applying(to: "")); XCTAssertEqual(w.fields.rating, 5)
            XCTAssertEqual(h.metadata.createdAt, f.h.metadata.createdAt); XCTAssertEqual(h.metadata.originDeviceID, f.h.metadata.originDeviceID)
            XCTAssertEqual(h.fields.relativePath, f.h.fields.relativePath); XCTAssertEqual(h.fields.originalEXIFDateTime, f.h.fields.originalEXIFDateTime)
            XCTAssertNil(h.fields.utcOffsetMinutes); XCTAssertEqual(h.fields.exifJSON, f.h.fields.exifJSON)
            let after = try await f.fileBytes(); XCTAssertEqual(after, before)
            edit = PhotoEdit(); edit.rating = .set(nil); try await f.apply(edit, to: [h])
            let cleared = try await f.store.photoDetail(id: h.id).photo
            XCTAssertNil(cleared.fields.rating); XCTAssertTrue(cleared.fields.isFeatured); XCTAssertEqual(cleared.fields.title, h.fields.title)
        }
    }

    func testMixedReferenceEvidenceBatchRejectsAllAndKeepsAttribution() async throws {
        try await withEditingFixture { f in
            let targets = try await f.tokens([f.h, f.reference])
            var edit = PhotoEdit(); edit.title = .set("must roll back"); edit.addObservations = [f.observation.id]
            do { _ = try await f.store.editPhotos(targets, edit: edit); XCTFail("External references cannot become evidence") }
            catch PhotoEditingError.invalid { }
            let h = try await f.store.photoDetail(id: f.h.id); let reference = try await f.store.photoDetail(id: f.reference.id)
            XCTAssertEqual(h.photo, f.h); XCTAssertTrue(h.observations.isEmpty); XCTAssertEqual(reference.photo, f.reference)
            edit = PhotoEdit(); edit.rating = .set(4); edit.featured = .set(true); edit.taxa = [.identify(f.a.id, .candidate)]
            try await f.apply(edit, to: [f.reference])
            let after = try await f.store.photoDetail(id: f.reference.id).photo
            XCTAssertEqual(after.fields.externalAuthor, f.reference.fields.externalAuthor); XCTAssertNil(after.fields.photographerPersonID)
            XCTAssertEqual(after.fields.externalLicenseURL, f.reference.fields.externalLicenseURL); XCTAssertFalse(after.fields.isPersonalRepresentative)
        }
    }

    func testInvalidLatePhotoValidationRollsBackRelationsAndEveryTarget() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.rating = .set(6); edit.taxa = [.identify(f.a.id, .confirmed)]; edit.addObservations = [f.observation.id]
            do { try await f.apply(edit, to: [f.h, f.w]); XCTFail("Invalid rating must reject transaction") }
            catch AtlasDataError.invalidField { }
            let h = try await f.store.photoDetail(id: f.h.id); let w = try await f.store.photoDetail(id: f.w.id)
            XCTAssertEqual(h.photo, f.h); XCTAssertEqual(w.photo, f.w); XCTAssertTrue(h.taxa.isEmpty); XCTAssertTrue(h.observations.isEmpty)
        }
    }

    func testStalePhotoBatchDoesNotPartiallyUpdateOtherSelection() async throws {
        try await withEditingFixture { f in
            let stale = try await f.tokens([f.h, f.w])
            var edit = PhotoEdit(); edit.title = .set("[TEST FIXTURE] concurrent edit"); try await f.apply(edit, to: [f.w])
            edit.featured = .set(true)
            do { _ = try await f.store.editPhotos(stale, edit: edit); XCTFail("Stale selection must fail") } catch PhotoEditingError.stale { }
            let h = try await f.store.photoDetail(id: f.h.id).photo; let w = try await f.store.photoDetail(id: f.w.id).photo
            XCTAssertEqual(h, f.h); XCTAssertFalse(w.fields.isFeatured); XCTAssertEqual(w.fields.title, "[TEST FIXTURE] concurrent edit")
        }
    }

    func testStaleRelationshipDetectedEvenWhenPhotoRevisionUnchanged() async throws {
        try await withEditingFixture { f in
            let tokens = try await f.tokens([f.h])
            _ = try await f.store.associatePhotoWithObservation(PhotoObservationFields(photoID: f.h.id, observationID: f.observation.id))
            var edit = PhotoEdit(); edit.featured = .set(true)
            do { _ = try await f.store.editPhotos(tokens, edit: edit); XCTFail("Association change must invalidate selection") } catch PhotoEditingError.stale { }
            let detail = try await f.store.photoDetail(id: f.h.id); XCTAssertFalse(detail.photo.fields.isFeatured); XCTAssertEqual(detail.observations.count, 1)
        }
    }

    func testRemovingAndReaddingRevivesSameRelationshipUUIDAndKeepsEvidenceIndependent() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; edit.addObservations = [f.observation.id]
            try await f.apply(edit, to: [f.h])
            let original = try await f.store.photoDetail(id: f.h.id)
            edit = PhotoEdit(); edit.taxa = [.remove(f.a.id)]; edit.removeObservations = [f.observation.id]; try await f.apply(edit, to: [f.h])
            let removed = try await f.store.photoDetail(id: f.h.id); XCTAssertTrue(removed.taxa.isEmpty); XCTAssertTrue(removed.observations.isEmpty)
            edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .candidate)]; edit.addObservations = [f.observation.id]; try await f.apply(edit, to: [f.h])
            let revived = try await f.store.photoDetail(id: f.h.id)
            XCTAssertEqual(revived.taxa.first?.id, original.taxa.first?.id); XCTAssertEqual(revived.observations.first?.id, original.observations.first?.id)
            XCTAssertEqual(revived.taxa.first?.link.metadata.revision, 3); XCTAssertEqual(revived.observations.first?.link.metadata.revision, 3)
            XCTAssertEqual(revived.photo.fields.identificationStatus, .candidate)
            let observations = try await f.store.observations(); XCTAssertEqual(observations, [f.observation])
        }
    }

    func testPhotographerCorrectionNeverChangesObserversClassificationOrStoredFilenameAndReopens() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.photographerID = .set(f.w.fields.photographerPersonID!); edit.addObservations = [f.observation.id]
            try await f.apply(edit, to: [f.h])
            let detail = try await f.store.photoDetail(id: f.h.id)
            XCTAssertEqual(detail.photo.fields.photographerPersonID, f.w.fields.photographerPersonID)
            XCTAssertEqual(detail.photo.fields.storedFilename, f.h.fields.storedFilename); XCTAssertTrue(detail.taxa.isEmpty)
            XCTAssertEqual(detail.photo.fields.identificationStatus, .unidentified)
            let observers = try await f.store.observers(); XCTAssertEqual(observers.map(\.fields.personID), [f.w.fields.photographerPersonID!])
            try await f.store.close()
            let reopened = try await LibraryStore.openWithFamily(root: f.root, mode: .existing)
            let after = try await reopened.photoDetail(id: f.h.id); XCTAssertEqual(after, detail)
            let observations = try await reopened.observations(); XCTAssertEqual(observations, [f.observation])
            try await reopened.close()
        }
    }

    func testExternalPhotographerAndRepresentativeEditsAreRejectedIndividually() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.photographerID = .set(f.h.fields.photographerPersonID!)
            do { try await f.apply(edit, to: [f.reference]); XCTFail("External photographer correction must fail") } catch PhotoEditingError.invalid { }
            edit = PhotoEdit(); edit.personalRepresentative = .set(true)
            do { try await f.apply(edit, to: [f.reference]); XCTFail("External representative must fail") } catch PhotoEditingError.invalid { }
            let after = try await f.store.photoDetail(id: f.reference.id).photo; XCTAssertEqual(after, f.reference)
        }
    }

    func testMissingTargetAndAmbiguousChangesLeaveBatchUntouched() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(UUID(), .confirmed)]; edit.featured = .set(true)
            do { try await f.apply(edit, to: [f.h, f.w]); XCTFail("Missing taxon must fail") } catch AtlasDataError.recordNotFound { }
            edit = PhotoEdit(); edit.addObservations = [f.observation.id]; edit.removeObservations = [f.observation.id]
            do { try await f.apply(edit, to: [f.h]); XCTFail("Ambiguous patch must fail") } catch PhotoEditingError.invalid { }
            let h = try await f.store.photoDetail(id: f.h.id).photo; XCTAssertEqual(h, f.h)
        }
    }
}

/// A link made by hand from a photo to one of an outing's observations settles which outing the photo belongs to.
final class PhotoOutingLinkTests: XCTestCase, @unchecked Sendable {
    func testAPhotoLinkedToAnObservationBelongsToThatObservationsOuting() async throws {
        try await withEditingFixture { f in
            let none = try await f.store.photoOutingLinks()
            XCTAssertTrue(none.isEmpty)
            var edit = PhotoEdit(); edit.addObservations = [f.observation.id]
            try await f.apply(edit, to: [f.h])
            let keys = try await f.store.outingKeys(observationID: f.observation.id)
            XCTAssertFalse(keys.isEmpty)
            let links = try await f.store.photoOutingLinks()
            XCTAssertEqual(links, [f.h.id: Set(keys)], "only the linked photo, with its observation's outing")
            edit = PhotoEdit(); edit.removeObservations = [f.observation.id]
            try await f.apply(edit, to: [f.h])
            let removed = try await f.store.photoOutingLinks()
            XCTAssertTrue(removed.isEmpty, "removing the link removes the outing")
        }
    }
}

struct EditingFixture: Sendable {
    let root: URL
    let sourceRoot: URL
    let store: LibraryStore
    let h: Photo
    let w: Photo
    let reference: Photo
    let a: Taxon
    let b: Taxon
    let observation: Observation

    func tokens(_ photos: [Photo]) async throws -> [PhotoEditToken] {
        var result: [PhotoEditToken] = []
        for photo in photos { result.append(try await store.photoDetail(id: photo.id).editToken) }
        return result
    }
    func apply(_ edit: PhotoEdit, to photos: [Photo]) async throws { _ = try await store.editPhotos(tokens(photos), edit: edit) }
    func fileBytes() async throws -> [String: Data] {
        var result: [String: Data] = [:]
        for photo in [h, w, reference] {
            result[photo.fields.relativePath] = try Data(contentsOf: root.appendingPathComponent(photo.fields.relativePath))
            result[photo.fields.originalFilename] = try Data(contentsOf: sourceRoot.appendingPathComponent(photo.fields.originalFilename))
        }
        return result
    }
}

func withEditingFixture(_ operation: (EditingFixture) async throws -> Void) async throws {
    let temp = try TemporaryDirectory(); let root = temp.url.appendingPathComponent("Library"); let sources = temp.url.appendingPathComponent("Sources")
    let store = try await LibraryStore.openWithFamily(root: root)
    do {
        let people = try await store.snapshot().people
        var drafts: [JPEGImportDraft] = []
        for (i, name) in ["TEST_FIXTURE_HC.jpg", "TEST_FIXTURE_WC.jpg", "TEST_FIXTURE_REFERENCE.jpg"].enumerated() {
            let url = sources.appendingPathComponent(name); try JPEGFixture.write(url, color: UInt8(25 + i * 90), date: i == 0 ? "2026:01:02 03:04:05" : nil)
            var draft = JPEGImportDraft(source: try JPEGInspector.inspect(url))
            if i < 2 { draft.photographerID = people[i].id }
            else {
                draft.mediaRole = .externalReference; draft.attribution.author = "TEST FIXTURE external author"
                draft.attribution.sourceURL = "https://example.org/test-fixture"; draft.attribution.license = "TEST FIXTURE license"
                draft.attribution.licenseURL = "https://example.org/license"
            }
            drafts.append(draft)
        }
        let result = try await store.importJPEGs(drafts); XCTAssertEqual(result.imported, 3)
        let photos = try await store.readyPhotos()
        var fields = TaxonFields(scientificName: "TEST FIXTURE alpha"); fields.chineseName = "测试分类甲"; fields.japaneseName = "テスト甲"; fields.englishName = "Fixture alpha"
        let a = try await store.createTaxon(fields)
        let b = try await store.createTaxon(TaxonFields(scientificName: "TEST FIXTURE beta"))
        var observation = ObservationFields(observedOn: "2026-01-02")
        observation.description = "TEST FIXTURE, fictional observation"; observation.originalScientificName = "TEST FIXTURE beta"
        observation.taxonID = b.id; observation.identificationStatus = .confirmed; observation.count = .unknown; observation.rawCount = "X"
        let saved = try await store.createObservation(observation, observerIDs: [people[1].id])
        try await operation(EditingFixture(root: root, sourceRoot: sources, store: store,
            h: photos.first { $0.fields.originalFilename == "TEST_FIXTURE_HC.jpg" }!,
            w: photos.first { $0.fields.originalFilename == "TEST_FIXTURE_WC.jpg" }!,
            reference: photos.first { $0.fields.mediaRole == .externalReference }!, a: a, b: b, observation: saved))
        try? await store.close(); temp.remove()
    } catch { try? await store.close(); temp.remove(); throw error }
}
