import Foundation
import XCTest
@testable import NatureAtlasCore

/// All records are synthetic fixtures in random temporary libraries, never user imports.
final class ArchiveRelationshipTests: XCTestCase, @unchecked Sendable {
    func testChecklistIdentityIsScopedToAccountAndSupportsMultipleSpeciesRows() async throws {
        try await withFixture { f in
            let h = try await f.store.createChecklist(ChecklistFields(sourceAccountID: f.helenAccount.id, submissionID: "S_TEST_SHARED", observedOn: "2026-10-18"))
            let w = try await f.store.createChecklist(ChecklistFields(sourceAccountID: f.wendyAccount.id, submissionID: "S_TEST_SHARED", observedOn: "2026-10-18"))
            XCTAssertNotEqual(h.id, w.id)
            let first = try await f.store.createObservation(f.ebird(checklist: h, item: "fixture-species-a"), observerIDs: [f.helen])
            let second = try await f.store.createObservation(f.ebird(checklist: h, item: "fixture-species-b"), observerIDs: [f.helen])
            XCTAssertNotEqual(first.id, second.id)
            XCTAssertEqual(first.fields.count, .unknown)
            XCTAssertEqual(first.fields.rawCount, "X")
            XCTAssertNil(first.fields.observedTime)
            XCTAssertNil(first.fields.utcOffsetMinutes)
            let summary = try await f.store.observationSummary()
            XCTAssertEqual(summary.recordCount, 2)
            XCTAssertEqual(summary.knownCountSubtotal, 0)
            XCTAssertEqual(summary.unknownCountRecords, 2)
        }
    }

    func testDuplicateAndChangedSourceRecordsAreRejectedWithoutOverwriting() async throws {
        try await withFixture { f in
            let checklist = try await f.store.createChecklist(ChecklistFields(sourceAccountID: f.helenAccount.id, submissionID: "S_TEST_1", observedOn: "2026-10-18"))
            var fields = f.ebird(checklist: checklist, item: "fixture-species-a")
            fields.description = "[TEST FIXTURE] original notes"
            let saved = try await f.store.createObservation(fields, observerIDs: [f.helen])
            do { _ = try await f.store.createChecklist(checklist.fields); XCTFail("Duplicate checklist must fail") }
            catch AtlasDataError.duplicateIdentity { }
            fields.description = "[TEST FIXTURE] conflicting change"
            do { _ = try await f.store.createObservation(fields, observerIDs: [f.helen]); XCTFail("Conflict must not overwrite") }
            catch AtlasDataError.duplicateIdentity { }
            let after = try await f.store.observations()
            XCTAssertEqual(after, [saved])
            let observers = try await f.store.observers()
            XCTAssertEqual(observers.count, 1)
        }
    }

    func testTaxonMappingIsExplicitVersionedAndKeepsOriginalSourceNames() async throws {
        try await withFixture { f in
            var fields = TaxonFields(scientificName: "Alcedo atthis")
            fields.chineseName = "普通翠鸟"; fields.englishName = "Common Kingfisher"; fields.status = .accepted
            let taxon = try await f.store.createTaxon(fields)
            var ebird = TaxonMappingFields(source: .ebird, originalScientificName: "Alcedo atthis")
            ebird.sourceTaxonID = "fixture-kingfisher"; ebird.originalCommonName = "普通翠鸟"
            ebird.taxonomyVersion = "fixture-2026"; ebird.taxonID = taxon.id; ebird.status = .confirmed
            let e = try await f.store.createTaxonMapping(ebird)
            var inat = TaxonMappingFields(source: .inaturalist, originalScientificName: "Alcedo atthis")
            inat.sourceTaxonID = "fixture-123"; inat.originalCommonName = "Common Kingfisher"
            inat.taxonID = taxon.id; inat.status = .confirmed
            let i = try await f.store.createTaxonMapping(inat)
            XCTAssertEqual(e.fields.taxonID, i.fields.taxonID)
            XCTAssertNotEqual(e.fields.originalCommonName, i.fields.originalCommonName)
            do { _ = try await f.store.createTaxonMapping(ebird); XCTFail("Duplicate source taxon must fail") }
            catch AtlasDataError.duplicateIdentity { }
            ebird.taxonomyVersion = "fixture-2027"
            _ = try await f.store.createTaxonMapping(ebird)
            let pending = try await f.store.createTaxonMapping(TaxonMappingFields(source: .ebird, originalScientificName: "Uncertain source name"))
            XCTAssertNil(pending.fields.taxonID)
            XCTAssertNil(pending.fields.sourceTaxonID)
            XCTAssertEqual(pending.fields.status, .pending)
        }
    }

    func testMatchingScientificNamesDoNotMergeAndLanguageFallbackDoesNotInventNames() async throws {
        try await withFixture { f in
            var fields = TaxonFields(scientificName: "Alcedo atthis")
            fields.englishName = "Common Kingfisher"
            let first = try await f.store.createTaxon(fields)
            let second = try await f.store.createTaxon(fields)
            XCTAssertNotEqual(first.id, second.id)
            XCTAssertEqual(first.fields.displayName(preferredLanguages: [.japanese, .chinese, .english]), "Common Kingfisher")
            XCTAssertEqual(first.fields.displayName(preferredLanguages: [.japanese, .chinese]), "Alcedo atthis")
            _ = try await f.store.createTaxonName(TaxonNameFields(taxonID: first.id, name: "[TEST] source synonym", language: "la", kind: .synonym, source: "fixture"))
            var mammal = TaxonFields(scientificName: "Vulpes vulpes")
            mammal.lineage.kingdom = "Animalia"; mammal.lineage.className = "Mammalia"; mammal.lineage.family = "Canidae"
            let fox = try await f.store.createTaxon(mammal)
            XCTAssertEqual(fox.fields.lineage.className, "Mammalia")
        }
    }

    func testMultipleObserversAndIndependentRecordsUseDistinctSpeciesNotSumOfLifeLists() async throws {
        try await withFixture { f in
            let species = try await f.store.createTaxon(TaxonFields(scientificName: "Alcedo atthis"))
            var fields = ObservationFields(observedOn: "2026-10-18")
            fields.taxonID = species.id; fields.identificationStatus = .confirmed; fields.count = .unknown; fields.rawCount = "X"
            _ = try await f.store.createObservation(fields, observerIDs: [f.helen, f.helen, f.wendy])
            fields.count = .exact(3); fields.rawCount = "3"
            _ = try await f.store.createObservation(fields, observerIDs: [f.wendy])
            var genus = TaxonFields(scientificName: "Alcedo"); genus.rank = .genus
            let genusRecord = try await f.store.createTaxon(genus)
            fields.taxonID = genusRecord.id; fields.count = .notRecorded; fields.rawCount = nil
            _ = try await f.store.createObservation(fields, observerIDs: [f.helen])
            let joint = try await f.store.observationSummary()
            let helen = try await f.store.observationSummary(personID: f.helen)
            let wendy = try await f.store.observationSummary(personID: f.wendy)
            XCTAssertEqual(joint.recordCount, 3)
            XCTAssertEqual(joint.observedSpeciesCount, 1)
            XCTAssertEqual(helen.observedSpeciesCount, 1)
            XCTAssertEqual(wendy.observedSpeciesCount, 1)
            XCTAssertEqual(joint.knownCountSubtotal, 3)
            XCTAssertEqual(joint.unknownCountRecords, 1)
            XCTAssertEqual(joint.unrecordedCountRecords, 1)
            let observers = try await f.store.observers()
            XCTAssertEqual(observers.count, 4)
        }
    }

    func testCandidateAndZeroCountRecordsDoNotInflateObservedSpecies() async throws {
        try await withFixture { f in
            let taxon = try await f.store.createTaxon(TaxonFields(scientificName: "Alcedo atthis"))
            var fields = ObservationFields(observedOn: "2026-10-18")
            fields.taxonID = taxon.id; fields.identificationStatus = .candidate; fields.count = .exact(3)
            _ = try await f.store.createObservation(fields, observerIDs: [f.helen])
            fields.identificationStatus = .confirmed; fields.count = .exact(0)
            _ = try await f.store.createObservation(fields, observerIDs: [f.helen])
            let summary = try await f.store.observationSummary()
            XCTAssertEqual(summary.recordCount, 2)
            XCTAssertEqual(summary.observedSpeciesCount, 0)
            XCTAssertEqual(summary.knownCountSubtotal, 3)
        }
    }

    func testINaturalistIsIndependentOfChecklistAndPreservesObscuredCoordinates() async throws {
        try await withFixture { f in
            var location = LocationFields(name: "[TEST FIXTURE] obscured location")
            location.source = .inaturalist; location.latitude = 35.5; location.longitude = 140.1
            location.accuracyMeters = 5000; location.coordinatePrecision = .obscured
            let place = try await f.store.createLocation(location)
            var observation = ObservationFields(observedOn: "2026-10-18")
            observation.source = .inaturalist; observation.sourceAccountID = f.inatAccount.id; observation.sourceRecordID = "fixture-observation-1"
            observation.locationID = place.id; observation.qualityGrade = "research"; observation.originalTaxonID = "fixture-taxon-id"
            observation.originalScientificName = "Alcedo atthis"; observation.originalCommonName = "Common Kingfisher"
            observation.observationURL = "https://example.invalid/observations/fixture-1"
            observation.rawPayload = "{\"fixture\":true,\"coordinates_obscured\":true,\"note\":\"中文 / カワセミ\"}"
            let saved = try await f.store.createObservation(observation, observerIDs: [f.helen])
            XCTAssertEqual(saved.fields, observation)
            let checklists = try await f.store.checklists()
            XCTAssertTrue(checklists.isEmpty)
            let places = try await f.store.locations()
            XCTAssertEqual(places.first?.fields, location)
        }
    }

    func testInvalidCoordinatesDatesCountsAndOffsetsAreRejected() async throws {
        try await withFixture { f in
            var location = LocationFields(name: "[TEST FIXTURE] invalid location")
            location.latitude = 91; location.longitude = 140
            do { _ = try await f.store.createLocation(location); XCTFail("Latitude out of range") }
            catch AtlasDataError.invalidField { }
            location.latitude = 35; location.coordinatePrecision = .withheld
            do { _ = try await f.store.createLocation(location); XCTFail("Withheld coordinates cannot be populated") }
            catch AtlasDataError.invalidField { }
            location.latitude = nil; location.longitude = nil
            _ = try await f.store.createLocation(location)
            for value in ["2026-02-29", "2026-13-01", "2026-10-00"] {
                do { _ = try await f.store.createObservation(ObservationFields(observedOn: value), observerIDs: [f.helen]); XCTFail("Invalid date") }
                catch AtlasDataError.invalidField { }
            }
            var fields = ObservationFields(observedOn: "2024-02-29")
            fields.rawCount = "X"; fields.count = .exact(1)
            do { _ = try await f.store.createObservation(fields, observerIDs: [f.helen]); XCTFail("X cannot be 1") }
            catch AtlasDataError.invalidField { }
            fields.rawCount = nil; fields.count = .exact(-1)
            do { _ = try await f.store.createObservation(fields, observerIDs: [f.helen]); XCTFail("Negative count") }
            catch AtlasDataError.invalidField { }
            fields.count = .notRecorded; fields.utcOffsetMinutes = 540
            do { _ = try await f.store.createObservation(fields, observerIDs: [f.helen]); XCTFail("No timezone without time") }
            catch AtlasDataError.invalidField { }
            fields.utcOffsetMinutes = nil
            let leapDay = try await f.store.createObservation(fields, observerIDs: [f.helen])
            XCTAssertEqual(leapDay.fields.observedOn, "2024-02-29")
        }
    }

    func testSameDaySameLocationDoesNotAutomaticallyMergeFieldSessions() async throws {
        try await withFixture { f in
            let location = try await f.store.createLocation(LocationFields(name: "[TEST FIXTURE] same park"))
            var fields = FieldSessionFields(activityDate: "2026-10-18")
            fields.locationID = location.id; fields.startTime = "15:00:00"; fields.endTime = "16:00:00"
            fields.notes = "[TEST FIXTURE] independent outing"
            let first = try await f.store.createFieldSession(fields, participantIDs: [f.helen, f.wendy])
            let second = try await f.store.createFieldSession(fields, participantIDs: [f.helen])
            XCTAssertNotEqual(first.id, second.id)
            let participants = try await f.store.participants()
            XCTAssertEqual(participants.count, 3)
            XCTAssertNil(first.fields.utcOffsetMinutes)
        }
    }

    func testAccountPlatformChecklistAndSourceIDCannotBeCrossLinked() async throws {
        try await withFixture { f in
            let checklist = try await f.store.createChecklist(ChecklistFields(sourceAccountID: f.helenAccount.id, submissionID: "S_TEST_OWNER", observedOn: "2026-10-18"))
            var fields = f.ebird(checklist: checklist, item: "fixture-species-a")
            fields.sourceAccountID = f.wendyAccount.id
            do { _ = try await f.store.createObservation(fields, observerIDs: [f.wendy]); XCTFail("Wrong account") }
            catch AtlasDataError.invalidRelationship { }
            fields.sourceAccountID = f.helenAccount.id; fields.sourceRecordID = "S_TEST_DIFFERENT"
            do { _ = try await f.store.createObservation(fields, observerIDs: [f.helen]); XCTFail("Wrong submission identity") }
            catch AtlasDataError.invalidRelationship { }
            do {
                _ = try await f.store.createChecklist(ChecklistFields(sourceAccountID: f.inatAccount.id, submissionID: "S_TEST_INAT", observedOn: "2026-10-18"))
                XCTFail("iNaturalist is not a Checklist source")
            } catch AtlasDataError.invalidRelationship { }
            let records = try await f.store.observations()
            XCTAssertTrue(records.isEmpty)
        }
    }

    func testObserverFailureRollsBackObservationAndSessionParticipantFailureRollsBackSession() async throws {
        try await withFixture { f in
            do {
                _ = try await f.store.createObservation(ObservationFields(observedOn: "2026-10-18"), observerIDs: [f.helen, UUID()])
                XCTFail("Invalid observer must rollback")
            } catch AtlasDataError.invalidRelationship { }
            do {
                _ = try await f.store.createFieldSession(FieldSessionFields(activityDate: "2026-10-18"), participantIDs: [f.helen, UUID()])
                XCTFail("Invalid participant must rollback")
            } catch AtlasDataError.invalidRelationship { }
            let snapshot = try await f.store.snapshot()
            let observers = try await f.store.observers(), participants = try await f.store.participants()
            XCTAssertEqual(snapshot.inventory.observations, 0)
            XCTAssertEqual(snapshot.inventory.fieldSessions, 0)
            XCTAssertTrue(observers.isEmpty); XCTAssertTrue(participants.isEmpty)
        }
    }

    func testPhotoRelationsAndPhotographerSurviveReopenAndConfigurationChanges() async throws {
        try await withFixture { f in
            let taxon = try await f.store.createTaxon(TaxonFields(scientificName: "Alcedo atthis"))
            let secondTaxon = try await f.store.createTaxon(TaxonFields(scientificName: "Vulpes vulpes"))
            let session = try await f.store.createFieldSession(FieldSessionFields(activityDate: "2026-10-18"), participantIDs: [f.helen, f.wendy])
            var observed = ObservationFields(observedOn: "2026-10-18")
            observed.taxonID = taxon.id; observed.identificationStatus = .confirmed; observed.sessionID = session.id
            let observation = try await f.store.createObservation(observed, observerIDs: [f.helen])
            var fields = f.photo(hashCharacter: "a", filename: "fixture-a.jpg")
            fields.photographerPersonID = f.wendy; fields.cameraDeviceID = f.camera.id
            fields.originalEXIFDateTime = "2026:10:18 15:58:42"; fields.captureLocal = "2026-10-18T15:58:42"
            fields.subsecond = "123"; fields.correctedCaptureLocal = "2026-10-18T15:59:42"; fields.correctedOffsetMinutes = 540
            fields.pixelWidth = 1000; fields.pixelHeight = 800; fields.fileSize = 100
            fields.exifJSON = "{\"fixture\":true,\"Model\":\"SYNTHETIC\"}"; fields.rating = 5; fields.isFeatured = true
            fields.title = "[TEST FIXTURE] 多物种照片"; fields.description = "中文 / 日本語 / English"
            let photo = try await f.store.createPhotoRecord(fields)
            XCTAssertNil(photo.fields.utcOffsetMinutes)
            let firstLink = try await f.store.associatePhotoWithTaxon(PhotoTaxonFields(photoID: photo.id, taxonID: taxon.id, status: .confirmed))
            let repeatedLink = try await f.store.associatePhotoWithTaxon(firstLink.fields)
            XCTAssertEqual(firstLink, repeatedLink)
            _ = try await f.store.associatePhotoWithTaxon(PhotoTaxonFields(photoID: photo.id, taxonID: secondTaxon.id, status: .candidate))
            let observationLink = try await f.store.associatePhotoWithObservation(PhotoObservationFields(photoID: photo.id, observationID: observation.id))
            _ = try await f.store.associatePhotoWithObservation(observationLink.fields)
            _ = try await f.store.associatePhotoWithSession(PhotoSessionFields(photoID: photo.id, sessionID: session.id))
            let linkedPhoto = try await f.store.photos().first!
            var expectedFields = photo.fields; expectedFields.identificationStatus = .confirmed
            XCTAssertEqual(linkedPhoto.fields, expectedFields)
            XCTAssertEqual(linkedPhoto.id, photo.id); XCTAssertEqual(linkedPhoto.metadata.revision, 2)
            var changedCamera = CameraDeviceInput(f.camera); changedCamera.code = "NEWCODE"
            _ = try await f.store.saveCamera(changedCamera, id: f.camera.id, expectedRevision: f.camera.metadata.revision)
            var stopped = PersonInput(displayName: "[TEST FIXTURE] stopped photographer", photographerCode: "WC", isActive: false)
            stopped.isActive = false
            _ = try await f.store.savePerson(stopped, id: f.wendy, expectedRevision: 1)
            try await f.store.close()
            let reopened = try await LibraryStore.openWithFamily(root: f.root, mode: .existing)
            let photos = try await reopened.photos(), taxonLinks = try await reopened.photoTaxa(), observationLinks = try await reopened.photoObservations()
            XCTAssertEqual(photos, [linkedPhoto])
            XCTAssertEqual(photos.first?.fields.photographerPersonID, f.wendy)
            XCTAssertEqual(taxonLinks.count, 2); XCTAssertEqual(observationLinks, [observationLink])
            let summary = try await reopened.observationSummary()
            XCTAssertEqual(summary.observedSpeciesCount, 1)
            let health = try await reopened.checkHealth(); XCTAssertTrue(health.isHealthy)
            try await reopened.close()
        }
    }

    func testExternalReferenceCannotAcquirePersonalCreditOrObservationEvidence() async throws {
        try await withFixture { f in
            let observation = try await f.store.createObservation(ObservationFields(observedOn: "2026-10-18"), observerIDs: [f.helen])
            let session = try await f.store.createFieldSession(FieldSessionFields(activityDate: "2026-10-18"))
            var reference = f.photo(hashCharacter: "b", filename: "fixture-reference.jpg")
            reference.mediaRole = .externalReference; reference.photographerPersonID = nil
            reference.externalAuthor = "[TEST FIXTURE] External author"; reference.externalSourceURL = "https://example.invalid/reference"
            reference.externalLicense = "CC0"; reference.externalLicenseURL = "https://creativecommons.org/publicdomain/zero/1.0/"
            let photo = try await f.store.createPhotoRecord(reference)
            do {
                _ = try await f.store.associatePhotoWithObservation(PhotoObservationFields(photoID: photo.id, observationID: observation.id))
                XCTFail("Reference cannot prove a personal observation")
            } catch AtlasDataError.invalidRelationship { }
            do {
                _ = try await f.store.associatePhotoWithSession(PhotoSessionFields(photoID: photo.id, sessionID: session.id))
                XCTFail("Reference cannot be an outing's photograph")
            } catch AtlasDataError.invalidRelationship { }
            reference.photographerPersonID = f.helen
            do { _ = try await f.store.createPhotoRecord(reference); XCTFail("Must not assign external credit to HC") }
            catch AtlasDataError.invalidField { }
            reference.photographerPersonID = nil; reference.externalLicense = nil
            do { _ = try await f.store.createPhotoRecord(reference); XCTFail("Missing license") }
            catch AtlasDataError.invalidField { }
            let links = try await f.store.photoObservations(); XCTAssertTrue(links.isEmpty)
        }
    }

    func testPhotoPathHashAndPendingStateAreValidatedWithoutCopyingFiles() async throws {
        try await withFixture { f in
            for path in ["/tmp/fixture.jpg", "Photos/../fixture.jpg", "Photos//fixture.jpg", "Photos/sub/other.jpg"] {
                var fields = f.photo(hashCharacter: "a", filename: "fixture.jpg"); fields.relativePath = path
                do { _ = try await f.store.createPhotoRecord(fields); XCTFail("Unsafe photo path") }
                catch AtlasDataError.invalidField { }
            }
            var fields = f.photo(hashCharacter: "a", filename: "fixture.jpg")
            fields.fileState = .ready
            do { _ = try await f.store.createPhotoRecord(fields); XCTFail("Metadata creation cannot verify a file") }
            catch AtlasDataError.invalidField { }
            fields.fileState = .pending
            let photo = try await f.store.createPhotoRecord(fields)
            XCTAssertNil(photo.fields.captureLocal); XCTAssertNil(photo.fields.originalEXIFDateTime)
            fields.storedFilename = "another.jpg"; fields.relativePath = "Photos/Undated/another.jpg"
            do { _ = try await f.store.createPhotoRecord(fields); XCTFail("Duplicate content hash") }
            catch AtlasDataError.duplicateIdentity { }
            let photos = try await f.store.photos()
            XCTAssertEqual(photos.count, 1)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: f.root.appendingPathComponent("Photos").path).isEmpty)
        }
    }

    func testDatabaseConstraintsRejectNullAttributionAndNumericUnknownCounts() async throws {
        try await withFixture { f in
            var fields = ObservationFields(observedOn: "2026-10-18"); fields.count = .unknown; fields.rawCount = "X"
            let observation = try await f.store.createObservation(fields, observerIDs: [f.helen])
            var reference = f.photo(hashCharacter: "c", filename: "fixture-reference.jpg")
            reference.mediaRole = .externalReference; reference.photographerPersonID = nil
            reference.externalAuthor = "[TEST FIXTURE] Author"; reference.externalSourceURL = "https://example.invalid/photo"
            reference.externalLicense = "CC0"; reference.externalLicenseURL = "https://creativecommons.org/publicdomain/zero/1.0/"
            let photo = try await f.store.createPhotoRecord(reference)
            let direct = try SQLiteConnection(url: f.root.appendingPathComponent("atlas.sqlite"))
            XCTAssertThrowsError(try direct.execute("UPDATE observations SET count_value = 1 WHERE id = ?", [.text(observation.id.uuidString)]))
            XCTAssertThrowsError(try direct.execute("UPDATE observations SET count_kind = 'exact', count_value = 1 WHERE id = ?", [.text(observation.id.uuidString)]))
            XCTAssertThrowsError(try direct.execute("UPDATE photos SET external_author = NULL WHERE id = ?", [.text(photo.id.uuidString)]))
            XCTAssertThrowsError(try direct.execute("UPDATE photos SET photographer_person_id = ? WHERE id = ?", [.text(f.helen.uuidString), .text(photo.id.uuidString)]))
            try direct.close()
        }
    }
}

private struct ArchiveFixture: Sendable {
    let root: URL
    let store: LibraryStore
    let helen: UUID
    let wendy: UUID
    let camera: CameraDevice
    let helenAccount: SourceAccount
    let wendyAccount: SourceAccount
    let inatAccount: SourceAccount

    func ebird(checklist: Checklist, item: String) -> ObservationFields {
        var fields = ObservationFields(observedOn: checklist.fields.observedOn)
        fields.source = .ebird; fields.sourceAccountID = checklist.fields.sourceAccountID
        fields.sourceRecordID = checklist.fields.submissionID; fields.sourceItemKey = item; fields.checklistID = checklist.id
        fields.count = .unknown; fields.rawCount = "X"; fields.rawPayload = "{\"fixture\":true}"
        return fields
    }

    func photo(hashCharacter: Character, filename: String) -> PhotoFields {
        var fields = PhotoFields(originalFilename: filename, storedFilename: filename,
                                 relativePath: "Photos/Undated/" + filename, sha256: String(repeating: String(hashCharacter), count: 64))
        fields.photographerPersonID = helen
        fields.title = "[TEST FIXTURE] pending metadata, not an imported JPEG"
        return fields
    }
}

private func withFixture(_ operation: (ArchiveFixture) async throws -> Void) async throws {
    let temporary = try TemporaryDirectory()
    let store = try await LibraryStore.openWithFamily(root: temporary.url)
    do {
        let snapshot = try await store.snapshot()
        let helen = snapshot.people.first { $0.photographerCode == "HC" }!.id
        let wendy = snapshot.people.first { $0.photographerCode == "WC" }!.id
        let h = try await store.createSourceAccount(SourceAccountFields(personID: helen, source: .ebird, username: "fixture-helen"))
        let w = try await store.createSourceAccount(SourceAccountFields(personID: wendy, source: .ebird, username: "fixture-wendy"))
        let i = try await store.createSourceAccount(SourceAccountFields(personID: helen, source: .inaturalist, username: "fixture-helen-inat"))
        try await operation(ArchiveFixture(root: temporary.url, store: store, helen: helen, wendy: wendy, camera: snapshot.cameras[0],
                                           helenAccount: h, wendyAccount: w, inatAccount: i))
        try await store.close(); temporary.remove()
    } catch {
        try? await store.close(); temporary.remove(); throw error
    }
}
