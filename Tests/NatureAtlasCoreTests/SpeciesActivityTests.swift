import Foundation
import XCTest
@testable import NatureAtlasCore

final class SpeciesActivityTests: XCTestCase, @unchecked Sendable {
    func testIndependentRecordsSharedObserversAndDynamicJointScope() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Activity aves")
        let third = try await f.store.savePerson(PersonInput(displayName: "Akira Mori", photographerCode: "AM"))
        let shared = try await f.observe(taxon, owners: [f.people[0].id, f.people[1].id], count: 90)
        _ = try await f.observe(taxon, owners: [f.people[0].id], count: 300)
        _ = try await f.observe(taxon, owners: [third.id], count: 12)
        _ = try await f.observe(taxon, owners: [f.people[0].id], count: 0)
        let single = try await f.summary(taxon, .person(f.people[0].id)), joint = try await f.summary(taxon)
        XCTAssertEqual(single.observationCount, 2); XCTAssertEqual(joint.observationCount, 3)
        XCTAssertEqual(joint.personIDs.count, 3); XCTAssertTrue(joint.initializedPersonIDs.isEmpty)
        let db = try f.db(); defer { try? db.close() }
        XCTAssertEqual(try db.query("SELECT * FROM checklists").count, 0)
        var filter = ObservationJournalFilter(); filter.taxonID = taxon.id; filter.lifeDexEvidenceOnly = true
        let page = try await f.store.observationJournal(filter, limit: 1)
        XCTAssertEqual(page.total, 3)
        filter.personID = f.people[1].id
        let other = try await f.store.observationJournal(filter)
        XCTAssertEqual(other.entries.map(\.id), [shared.id])
        _ = try await f.store.savePerson(PersonInput(displayName: third.displayName, photographerCode: third.photographerCode, isActive: false), id: third.id, expectedRevision: third.metadata.revision)
        let reduced = try await f.summary(taxon); XCTAssertEqual(reduced.observationCount, 2)
    }

    func testPhotoOnlyMultipleSpeciesPathsAndExternalReferenceExclusion() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Photo alpha"), b = try await f.taxon("Photo beta")
        let p = try await f.photo(a, owner: f.people[0])
        _ = try await f.store.associatePhotoWithTaxon(PhotoTaxonFields(photoID: p.id, taxonID: b.id, status: .candidate))
        try await f.verify(.photo,p.id)
        let singleCandidate = try await f.summary(b)
        let batchCandidates = try await f.store.speciesActivitySummaries(taxonIDs:[a.id,b.id])
        XCTAssertEqual(singleCandidate,batchCandidates[b.id],"Batch and single-species pending states must agree")
        var candidateFilter = PhotoBrowseFilter(); candidateFilter.taxonIDs = [b.id]; candidateFilter.lifeDexEvidenceOnly = true
        let candidatePage = try await f.store.browsePhotos(candidateFilter)
        XCTAssertEqual(candidatePage.total,0,"A confirmed identification must never qualify a candidate link to B")
        var confirmation = PhotoEdit(); confirmation.taxa = [.identify(b.id,.confirmed)]
        let token = try await f.store.photoDetail(id:p.id).editToken
        _ = try await f.store.editPhotos([token],edit:confirmation)
        try await f.verify(.photo, p.id)
        let observation = try await f.observe(a, owners: [f.people[0].id, f.people[1].id])
        let observation2 = try await f.observe(a, owners: [f.people[0].id])
        _ = try await f.store.associatePhotoWithObservation(PhotoObservationFields(photoID: p.id, observationID: observation.id))
        _ = try await f.store.associatePhotoWithObservation(PhotoObservationFields(photoID: p.id, observationID: observation2.id))
        _ = try await f.photo(a, owner: f.people[1])
        _ = try await f.photo(a, owner: f.people[0], role: .externalReference)
        let summaries = try await f.store.speciesActivitySummaries(taxonIDs: [a.id,b.id])
        XCTAssertEqual(summaries[a.id]?.personalPhotoCount, 2); XCTAssertEqual(summaries[a.id]?.observationCount, 2)
        XCTAssertEqual(summaries[b.id]?.personalPhotoCount, 1); XCTAssertEqual(summaries[b.id]?.observationCount, 0)
        let single = try await f.summary(a, .person(f.people[0].id)); XCTAssertEqual(single.personalPhotoCount, 1)
        var filter = PhotoBrowseFilter(); filter.taxonID = a.id; filter.lifeDexEvidenceOnly = true
        let page = try await f.store.browsePhotos(filter); XCTAssertEqual(page.total, 2)
        filter.personID = f.people[1].id
        let other = try await f.store.browsePhotos(filter); XCTAssertEqual(other.total, 1)
    }

    func testUnknownPendingUnavailableAndZeroAreDifferentWithoutInitialization() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let empty = try await f.taxon("Empty species"), pending = try await f.taxon("Pending species")
        _ = try await f.observe(pending, owners: [f.people[0].id], verified: false)
        _ = try await f.photo(pending, owner: f.people[0], status: .candidate, verified: false)
        let zero = try await f.summary(empty), waiting = try await f.summary(pending)
        XCTAssertEqual(zero.status, .complete); XCTAssertEqual(zero.observationCount, 0); XCTAssertEqual(zero.personalPhotoCount, 0)
        XCTAssertEqual(waiting.status, .needsReview); XCTAssertEqual(waiting.observationCount, 0); XCTAssertEqual(waiting.personalPhotoCount, 0)
        XCTAssertEqual(waiting.pendingObservationCount, 1); XCTAssertEqual(waiting.pendingPhotoCount, 1)
        let missing = try await f.store.speciesActivitySummary(taxonID: UUID())
        XCTAssertEqual(missing.status, .taxonUnavailable); XCTAssertNil(missing.observationCount)
        try await f.store.close()
        do { _ = try await f.summary(empty); XCTFail("Closed store must throw, never return zero") } catch {}
    }

    func testChangesInvalidateProvenanceUntilExplicitReviewAndNeverChangeNumbers() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Mutable name"), b = try await f.taxon("Second identity")
        let observation = try await f.observe(a, owners: [f.people[0].id]), photo = try await f.photo(a, owner: f.people[0])
        let preview = try await f.store.previewPersonalLifeDex(personIDs: f.people.map(\.id))
        _ = try await f.store.applyPersonalLifeDex(previewID: preview.id)
        let db = try f.db(); defer { try? db.close() }
        let ledger = try db.query("SELECT * FROM lifedex_entries").map(\.values)
        try db.execute("UPDATE taxa SET scientific_name='Renamed species',family='New family' WHERE id=?", [.text(a.id.uuidString)])
        var summary = try await f.summary(a); XCTAssertEqual(summary.observationCount, 1); XCTAssertEqual(summary.personalPhotoCount, 1)
        try db.execute("UPDATE photos SET photographer_person_id=? WHERE id=?", [.text(f.people[1].id.uuidString), .text(photo.id.uuidString)])
        summary = try await f.summary(a); XCTAssertEqual(summary.personalPhotoCount, 0); XCTAssertTrue(summary.reviewReasons.contains("evidence_changed_since_review"))
        try await f.verify(.photo, photo.id)
        let h = try await f.summary(a, .person(f.people[0].id)), w = try await f.summary(a, .person(f.people[1].id))
        XCTAssertEqual(h.personalPhotoCount, 0); XCTAssertEqual(w.personalPhotoCount, 1)
        try db.execute("UPDATE photo_taxa SET deleted_at='2026-01-01T00:00:00.000Z' WHERE photo_id=?", [.text(photo.id.uuidString)])
        summary = try await f.summary(a); XCTAssertEqual(summary.personalPhotoCount, 0)
        try db.execute("UPDATE observations SET deleted_at='2026-01-01T00:00:00.000Z' WHERE id=?", [.text(observation.id.uuidString)])
        summary = try await f.summary(a); XCTAssertEqual(summary.observationCount, 0)
        XCTAssertEqual(summary.status,.needsReview); XCTAssertTrue(summary.reviewReasons.contains("no_current_verified_evidence"))
        XCTAssertEqual(try db.query("SELECT * FROM lifedex_entries").map(\.values), ledger)
        _ = try await f.store.associatePhotoWithTaxon(PhotoTaxonFields(photoID: photo.id, taxonID: b.id, status: .confirmed))
        let pending = try await f.summary(b); XCTAssertEqual(pending.personalPhotoCount,0)
        try await f.verify(.photo,photo.id)
        let reassigned = try await f.summary(b); XCTAssertEqual(reassigned.personalPhotoCount,1)
        XCTAssertEqual(try db.query("SELECT * FROM lifedex_entries").map(\.values), ledger)
    }

    func testBlockedConceptAndSourceIdentityConflictsNeverCount() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Split species")
        _ = try await f.observe(a, owners: [f.people[0].id])
        let b = try await f.taxon("Split child alpha"), c = try await f.taxon("Split child beta")
        _ = try await f.store.recordLifeDexConceptChange(kind: .split, from: [a.id], to: [b.id,c.id], reason: "Isolated concept review fixture")
        let summary = try await f.summary(a)
        XCTAssertEqual(summary.observationCount, 0); XCTAssertEqual(summary.status, .needsReview)
        XCTAssertTrue(summary.reviewReasons.contains("concept_change"))
    }

    func testChecklistsIndividualsAndImportedIdentityAreNotObservationCounts() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Checklist species")
        let account = try await f.store.createSourceAccount(SourceAccountFields(personID: f.people[0].id, source: .ebird, username: "activity-fixture"))
        let checklist = try await f.store.createChecklist(ChecklistFields(sourceAccountID: account.id, submissionID: "ACTIVITY-FIXTURE", observedOn: "2021-04-05"))
        for index in 0..<2 {
            var fields = ObservationFields(observedOn: "2021-04-05"); fields.checklistID = checklist.id
            fields.source = .ebird; fields.sourceAccountID = account.id; fields.sourceRecordID = checklist.fields.submissionID; fields.sourceItemKey = "fixture-\(index)"
            fields.taxonID = a.id; fields.identificationStatus = .confirmed; fields.count = .exact(Int64(200 + index))
            let value = try await f.store.createObservation(fields, observerIDs: [f.people[0].id,f.people[1].id]); try await f.verify(.observation,value.id)
        }
        let counted = try await f.summary(a); XCTAssertEqual(counted.observationCount, 2)
        let db = try f.db(); defer { try? db.close() }
        XCTAssertEqual(try db.query("SELECT COUNT(*) AS n FROM checklists")[0].integer("n"),1)
        var source = ObservationFields(observedOn: "2021-04-05"); source.source = .ebird; source.sourceAccountID = account.id; source.sourceRecordID = checklist.fields.submissionID; source.checklistID = checklist.id; source.sourceItemKey = "identity-fixture"
        source.originalTaxonID = "fixture-bird"; source.originalScientificName = a.fields.scientificName
        source.taxonID = a.id; source.identificationStatus = .confirmed
        let observation = try await f.store.createObservation(source, observerIDs: [f.people[0].id]); try await f.verify(.observation,observation.id)
        var mapping = TaxonMappingFields(source: .ebird, originalScientificName: a.fields.scientificName)
        mapping.sourceTaxonID = "fixture-bird"; mapping.status = .rejected
        _ = try await f.store.createTaxonMapping(mapping)
        let blocked = try await f.summary(a)
        XCTAssertEqual(blocked.observationCount, 2); XCTAssertTrue(blocked.reviewReasons.contains("source_identity_conflict"))
    }

    func testPhotoReadinessDeletionAndUnconfirmedIdentityNeverCount() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Photo readiness species"), photo = try await f.photo(taxon, owner: f.people[0])
        let db = try f.db(); defer { try? db.close() }
        try db.execute("UPDATE photos SET file_state='missing' WHERE id=?", [.text(photo.id.uuidString)])
        let failed = try await f.summary(taxon); XCTAssertEqual(failed.personalPhotoCount,0); XCTAssertTrue(failed.reviewReasons.contains("photo_unavailable"))
        try db.execute("UPDATE photos SET file_state='ready' WHERE id=?", [.text(photo.id.uuidString)])
        try await f.verify(.photo,photo.id)
        try db.execute("UPDATE photos SET deleted_at='2026-01-01T00:00:00.000Z' WHERE id=?", [.text(photo.id.uuidString)])
        let deleted = try await f.summary(taxon); XCTAssertEqual(deleted.personalPhotoCount,0)
    }

    func testRestartAndBackupRestoreRetainActivityWithoutCreatingLedgerEntries() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Restored activity")
        _ = try await f.observe(taxon,owners:[f.people[0].id,f.people[1].id])
        _ = try await f.photo(taxon,owner:f.people[1])
        let before = try await f.summary(taxon)
        let backup = try await f.store.createBackup(at: f.temp.url.appendingPathComponent("Backup"))
        let restored = try LibraryBackup.restore(backup,to:f.temp.url.appendingPathComponent("Restored"))
        let recovered = try await LibraryStore.openWithFamily(root:restored.root,mode:.existing)
        let value = try await recovered.speciesActivitySummary(taxonID:taxon.id)
        XCTAssertEqual(value,before); try await recovered.close(); try await f.store.close()
        let reopened = try await LibraryStore.openWithFamily(root:f.temp.url.appendingPathComponent("Library"),mode:.existing)
        let again = try await reopened.speciesActivitySummary(taxonID:taxon.id)
        XCTAssertEqual(again,before); XCTAssertTrue(again.initializedPersonIDs.isEmpty); try await reopened.close()
    }

    func testUnknownOwnersAndTestMembersDoNotBecomePersonalActivity() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Ownership review species")
        let photo = try await f.photo(taxon,owner:f.people[0])
        let observation = try await f.observe(taxon,owners:[f.people[0].id])
        let db = try f.db(); defer { try? db.close() }
        try db.execute("UPDATE observation_observers SET deleted_at='2026-01-01T00:00:00.000Z' WHERE observation_id=?", [.text(observation.id.uuidString)])
        let unknown = try await f.summary(taxon)
        XCTAssertEqual(unknown.observationCount,0); XCTAssertEqual(unknown.personalPhotoCount,1)
        XCTAssertEqual(unknown.pendingObservationCount,1); XCTAssertEqual(unknown.pendingPhotoCount,0)
        XCTAssertTrue(unknown.reviewReasons.contains("unknown_owner"))
        let testPerson = try await f.store.savePerson(PersonInput(displayName:"TEST · Synthetic owner",photographerCode:"QA"))
        try db.execute("UPDATE photos SET photographer_person_id=? WHERE id=?", [.text(testPerson.id.uuidString),.text(photo.id.uuidString)])
        let excluded = try await f.summary(taxon)
        XCTAssertEqual(excluded.personalPhotoCount,0); XCTAssertEqual(excluded.pendingPhotoCount,0)
        do { _ = try await f.summary(taxon,.person(testPerson.id)); XCTFail("Test scope must not act as a verified personal scope") } catch {}
    }

    func testLargeBatchUsesExistingIndexesAndLeavesAllRowsUntouched() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Performance alpha"), b = try await f.taxon("Performance beta")
        let origin = try await f.store.snapshot().manifest.originDeviceID
        let db = try f.db(); defer { try? db.close() }
        var observationIDs: [UUID] = [], photoIDs: [UUID] = []
        try db.transaction {
            for index in 0..<10_000 {
                var fields = ObservationFields(observedOn: "2021-04-05"); fields.taxonID = index % 2 == 0 ? a.id : b.id; fields.identificationStatus = .confirmed
                let observation = try ArchiveRepository.insert(fields, into: db, origin: origin); observationIDs.append(observation.id)
                for person in f.people { _ = try ArchiveRepository.insert(ObserverFields(observationID: observation.id,personID: person.id), into: db,origin: origin) }
            }
            for index in 0..<1_000 {
                var fields = PhotoFields(originalFilename: "fixture-\(index).jpg", storedFilename: "fixture-\(index).jpg", relativePath: "Photos/Perf/fixture-\(index).jpg", sha256: String(format: "%064x", index))
                fields.fileState = .ready; fields.photographerPersonID = f.people[index % f.people.count].id
                fields.identificationStatus = .confirmed; fields.captureLocal = "2021-04-05T10:00:00"; fields.title = "Metadata-only performance fixture"
                let photo = try ArchiveRepository.insert(fields, into: db,origin:origin); photoIDs.append(photo.id)
                _ = try ArchiveRepository.insert(PhotoTaxonFields(photoID: photo.id, taxonID: index % 2 == 0 ? a.id : b.id, status: .confirmed), into: db,origin:origin)
            }
            for (kind,ids) in [(LifeDexEvidenceKind.observation,observationIDs),(.photo,photoIDs)] {
                let hashes = try LifeDexEvidenceQuery.sourceFingerprints(kind,ids:ids,database:db)
                for id in ids {
                    try db.execute("INSERT INTO lifedex_evidence_assessments(kind,record_id,disposition,source_fingerprint,reason,assessed_at,revision) VALUES (?,?,'verified',?,'Isolated synthetic performance fixture','2026-01-01T00:00:00.000Z',1)", [.text(kind.rawValue),.text(id.uuidString),.text(hashes[id]!)])
                }
            }
        }
        let before = try LifeDexEvidenceQuery.fingerprint(db)
        let start = Date()
        let values = try await f.store.speciesActivitySummaries(taxonIDs: [a.id,b.id])
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(values[a.id]?.observationCount,5_000); XCTAssertEqual(values[b.id]?.observationCount,5_000)
        XCTAssertEqual(values[a.id]?.personalPhotoCount,500); XCTAssertEqual(values[b.id]?.personalPhotoCount,500)
        XCTAssertEqual(try LifeDexEvidenceQuery.fingerprint(db),before)
        let plan = try db.query("EXPLAIN QUERY PLAN SELECT id FROM observations WHERE deleted_at IS NULL AND taxon_id=? AND identification_status='confirmed'", [.text(a.id.uuidString)])
        XCTAssertTrue(try plan.map { try $0.string("detail") }.joined().contains("observations_taxon_date_idx"))
        print("SPECIES_ACTIVITY_PERFORMANCE observations=10000 sharedObservers=20000 photos=1000 taxa=2 seconds=\(elapsed)")
    }

    func testQueriesAreReadOnlyAndPreferencesBackwardCompatible() async throws {
        let f = try await ActivityFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Read only species")
        _ = try await f.observe(a, owners: [f.people[0].id]); _ = try await f.photo(a, owner: f.people[1])
        let db = try f.db(); defer { try? db.close() }
        let before = try LifeDexEvidenceQuery.fingerprint(db)
        for _ in 0..<3 { _ = try await f.store.speciesActivitySummaries(taxonIDs: [a.id,UUID()]) }
        XCTAssertEqual(try LifeDexEvidenceQuery.fingerprint(db), before)
        XCTAssertTrue(try db.query("SELECT * FROM lifedex_profiles").isEmpty)
        let oldPhoto = try JSONDecoder().decode(PhotoBrowseFilter.self, from: JSONEncoder().encode(PhotoBrowseFilter()))
        XCTAssertNil(oldPhoto.lifeDexEvidenceOnly)
        var photos = PhotoBrowseFilter(); photos.lifeDexEvidenceOnly = true; photos.sort = .rating
        XCTAssertTrue(photos.hasFilters); photos.clearFilters(); XCTAssertNil(photos.lifeDexEvidenceOnly); XCTAssertEqual(photos.sort,.rating)
        var journal = ObservationJournalFilter(); journal.lifeDexEvidenceOnly = true; journal.search = "retained"
        journal.clearFilters(); XCTAssertNil(journal.lifeDexEvidenceOnly); XCTAssertEqual(journal.search,"retained")
    }
}

private struct ActivityFixture {
    let temp: TemporaryDirectory
    let store: LibraryStore
    let people: [Person]
    init() async throws {
        temp = try TemporaryDirectory(); store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        people = try await store.snapshot().people
    }
    func db() throws -> SQLiteConnection { try SQLiteConnection(url: temp.url.appendingPathComponent("Library/atlas.sqlite")) }
    func taxon(_ name: String) async throws -> Taxon {
        var fields = TaxonFields(scientificName: name); fields.status = .accepted; fields.classificationSource = "manual"
        return try await store.createTaxon(fields)
    }
    func observe(_ taxon: Taxon, owners: [UUID], count: Int64 = 1, verified: Bool = true) async throws -> Observation {
        var fields = ObservationFields(observedOn: "2021-04-05"); fields.taxonID = taxon.id; fields.identificationStatus = .confirmed; fields.count = .exact(count)
        let value = try await store.createObservation(fields, observerIDs: owners)
        if verified { try await verify(.observation,value.id) }; return value
    }
    func photo(_ taxon: Taxon, owner: Person, role: MediaRole = .personal, status: AssociationStatus = .confirmed, verified: Bool = true) async throws -> Photo {
        let source = temp.url.appendingPathComponent("Input/" + UUID().uuidString + ".jpg")
        let sequence = try await store.readyPhotos().count
        try JPEGFixture.write(source, color: UInt8((sequence * 60 + 20) % 255), date: "2021:04:05 10:00:00")
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(source)); draft.photographerID = role == .personal ? owner.id : nil; draft.mediaRole = role
        if role == .externalReference { draft.attribution.author = "Isolated reference fixture"; draft.attribution.sourceURL = "https://example.com/source"; draft.attribution.license = "CC0"; draft.attribution.licenseURL = "https://example.com/license" }
        let imported = try await store.importJPEGs([draft]); XCTAssertEqual(imported.imported,1)
        let photos = try await store.readyPhotos()
        let photo = try XCTUnwrap(photos.first { $0.fields.sha256 == draft.source.sha256 })
        _ = try await store.associatePhotoWithTaxon(PhotoTaxonFields(photoID: photo.id, taxonID: taxon.id, status: status))
        if verified && role == .personal && status == .confirmed { try await verify(.photo,photo.id) }; return photo
    }
    func verify(_ kind: LifeDexEvidenceKind, _ id: UUID) async throws {
        _ = try await store.assessLifeDexEvidence([LifeDexEvidenceSelection(kind: kind, recordID: id)], disposition: .verified, reason: "Explicit synthetic activity fixture in disposable library")
    }
    func summary(_ taxon: Taxon, _ scope: SpeciesActivityScope = .joint) async throws -> SpeciesActivitySummary { try await store.speciesActivitySummary(taxonID: taxon.id,scope:scope) }
}
