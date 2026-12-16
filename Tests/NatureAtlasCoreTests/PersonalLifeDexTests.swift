import Foundation
import XCTest
@testable import NatureAtlasCore

/// All evidence in these tests is fictional and confined to disposable libraries.
final class PersonalLifeDexTests: XCTestCase, @unchecked Sendable {
    func testV6MigrationIsAdditiveAndNeverInitializesPeople() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let layout = LibraryLayout(root: temp.url), manifest = try LibraryLayout(root: temp.url).prepare()
        let db = try SQLiteConnection(url: layout.database)
        try SchemaMigrator.migrate(db, through: 6); try ConfigurationRepository.seedFamily(db, manifest: manifest)
        var fields = TaxonFields(scientificName: "Existing species"); fields.status = .accepted
        let original = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID)
        let people = try ConfigurationRepository.people(db); try db.close()
        let store = try await LibraryStore.openWithFamily(root: temp.url, mode: .existing)
        assertCSVEqual(try await store.taxa(), [original]); assertCSVEqual(try await store.snapshot().people, people)
        assertCSVEqual(try await store.snapshot().schemaVersion, SchemaMigrator.currentVersion)
        let page = try await store.personalLifeDex(personID: people[0].id)
        XCTAssertFalse(page.isInitialized); XCTAssertEqual(page.total, 0)
        try await store.close()
    }

    func testFailedV7MigrationRollsBackAllLifeDexTables() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let db = try SQLiteConnection(url: temp.url.appendingPathComponent("old.sqlite")); defer { try? db.close() }
        try SchemaMigrator.migrate(db, through: 6)
        try db.execute("CREATE TABLE lifedex_entries(sentinel TEXT)")
        try db.execute("INSERT INTO lifedex_entries VALUES ('keep')")
        XCTAssertThrowsError(try SchemaMigrator.migrate(db))
        XCTAssertEqual(try db.query("PRAGMA user_version")[0].integer("user_version"), 6)
        XCTAssertTrue(try db.query("SELECT name FROM sqlite_master WHERE name IN ('lifedex_profiles','lifedex_runs','lifedex_events')").isEmpty)
        XCTAssertEqual(try db.query("SELECT sentinel FROM lifedex_entries")[0].string("sentinel"), "keep")
    }

    func testIndependentPeopleAndJointReadNeverAllocateAThirdSequence() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Alpha species"), b = try await f.taxon("Beta species"), c = try await f.taxon("Gamma species")
        _ = try await f.observe(a, owners: [f.h.id], date: "2020-01-01")
        _ = try await f.observe(b, owners: [f.h.id], date: "2021-01-01")
        _ = try await f.observe(c, owners: [f.w.id], date: "2019-01-01")
        _ = try await f.observe(a, owners: [f.w.id], date: "2020-01-01")
        let preview = try await f.preview(); XCTAssertEqual(preview.newEntryCount, 4)
        assertCSVEqual(try await f.store.jointLifeDex(personIDs: f.ids).count, 0)
        _ = try await f.store.applyPersonalLifeDex(previewID: preview.id)
        let h = try await f.store.personalLifeDex(personID: f.h.id), w = try await f.store.personalLifeDex(personID: f.w.id)
        XCTAssertEqual(h.entries.map(\.permanentNumber), [1, 2]); XCTAssertEqual(w.entries.map(\.permanentNumber), [1, 2])
        XCTAssertEqual(h.entries.first?.taxon.id, a.id); XCTAssertEqual(w.entries.last?.taxon.id, a.id)
        XCTAssertEqual(h.entries[0].formattedNumber, "No. 0001")
        let joint = try await f.store.jointLifeDex(personIDs: f.ids)
        XCTAssertEqual(joint.count, 3); XCTAssertEqual(joint.first { $0.id == a.id }?.personalEntries.count, 2)
        assertCSVEqual(try await f.preview().newEntryCount, 0)
        let db = try f.db(); defer { try? db.close() }
        XCTAssertEqual(try db.query("SELECT * FROM lifedex_profiles").count, 2)
    }

    func testObservedPhotographedAndRepresentativePhotosAreIndependent() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Observed only"), b = try await f.taxon("Photographed only"), c = try await f.taxon("Both species")
        _ = try await f.observe(a, owners: [f.h.id]); _ = try await f.observe(c, owners: [f.h.id])
        let bPhoto = try await f.photo(b, owner: f.h), cPhoto = try await f.photo(c, owner: f.h)
        let before = try await f.store.snapshot().inventory
        let preview = try await f.preview(); _ = try await f.store.applyPersonalLifeDex(previewID: preview.id)
        let entries = try await f.store.personalLifeDex(personID: f.h.id).entries
        let aEntry = try XCTUnwrap(entries.first { $0.taxon.id == a.id }), bEntry = try XCTUnwrap(entries.first { $0.taxon.id == b.id }), cEntry = try XCTUnwrap(entries.first { $0.taxon.id == c.id })
        XCTAssertTrue(aEntry.state.observed); XCTAssertFalse(aEntry.state.photographed); XCTAssertNil(aEntry.representativePhoto)
        XCTAssertFalse(bEntry.state.observed); XCTAssertTrue(bEntry.state.photographed); XCTAssertEqual(bEntry.representativePhoto?.id, bPhoto.id)
        XCTAssertTrue(cEntry.state.observed); XCTAssertTrue(cEntry.state.photographed); XCTAssertEqual(cEntry.representativePhoto?.id, cPhoto.id)
        assertCSVEqual(try await f.store.snapshot().inventory, before)
        assertCSVEqual(try await f.store.observations().count, 2)
        assertCSVEqual(try await f.store.checklists().count, 0)
        assertCSVEqual(try await f.store.personalLifeDex(personID: f.w.id).total, 0)
    }

    func testUnreviewedEvidenceTestTaxaNonSpeciesAndCandidatePhotosCannotGetNumbers() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let valid = try await f.taxon("Valid species"), demo = try await f.taxon("Demo species", source: "TEST · 演示分类"), family = try await f.taxon("Family taxon", rank: .family)
        let observation = try await f.observe(valid, owners: [f.h.id], verify: false)
        _ = try await f.observe(demo, owners: [f.h.id]); _ = try await f.observe(family, owners: [f.h.id])
        _ = try await f.photo(valid, owner: f.h, status: .candidate)
        var preview = try await f.preview(); XCTAssertEqual(preview.newEntryCount, 0)
        XCTAssertTrue(Set(preview.reviews.map(\.reason)).isSuperset(of: ["provenance_unreviewed", "test_taxon", "not_accepted_species", "identification_unconfirmed"]))
        try await f.verify(.observation, observation.id)
        preview = try await f.preview(); XCTAssertEqual(preview.newEntryCount, 1)
        XCTAssertFalse(preview.entries[0].state.photographed)
        let before = try await f.store.personalLifeDex(personID: f.h.id); XCTAssertFalse(before.isInitialized)
    }

    func testChronologyAndSameDayUseStableUUIDNotNameOrImportOrder() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let one = UUID(uuidString: "20000000-0000-4000-8000-000000000001")!, two = UUID(uuidString: "20000000-0000-4000-8000-000000000002")!
        let a = try await f.taxon("Zeta species", id: one), b = try await f.taxon("Alpha species", id: two), early = try await f.taxon("Earlier species")
        _ = try await f.observe(b, owners: [f.h.id], date: "2020-01-01")
        _ = try await f.observe(a, owners: [f.h.id], date: "2020-01-01")
        _ = try await f.observe(early, owners: [f.h.id], date: "2019-01-01")
        let first = try await f.preview(), again = try await f.preview()
        XCTAssertEqual(first.entries.map(\.taxonID), [early.id, a.id, b.id]); XCTAssertEqual(first.entries.map(\.permanentNumber), [1, 2, 3])
        XCTAssertEqual(first.entries.map(\.taxonID), again.entries.map(\.taxonID))
        let db = try f.db(); defer { try? db.close() }
        XCTAssertTrue(try db.query("SELECT * FROM lifedex_entries").isEmpty)
        XCTAssertTrue(try db.query("SELECT * FROM lifedex_profiles").isEmpty)
    }

    func testConflictingReferenceConceptsAndZeroCountsCannotEnroll() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Alcedo atthis"), absent = try await f.taxon("Absent species")
        _ = try await f.observe(a, owners: [f.h.id])
        var fields = ObservationFields(observedOn: "2020-01-01"); fields.taxonID = absent.id; fields.identificationStatus = .confirmed; fields.count = .exact(0)
        let zero = try await f.store.createObservation(fields, observerIDs: [f.h.id]); try await f.verify(.observation, zero.id)
        for (version, concept) in [("2025", "avibase-one"), ("2026", "avibase-two")] {
            let reference = try TaxonomyMatchingTests.reference(version: version, concept: concept)
            var mapping = TaxonMappingFields(source: .ebird, originalScientificName: "Alcedo atthis")
            mapping.sourceTaxonID = "comkin1"; mapping.taxonomyVersion = version; mapping.taxonID = a.id; mapping.status = .confirmed
            let saved = try await f.store.createTaxonMapping(mapping)
            let verification = TaxonomyMappingVerification(reference: reference.manifest, taxon: reference.taxa[0], algorithmVersion: "isolated-fixture")
            let db = try f.db(); try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?)", [.text("taxonomy.mapping.v1." + saved.id.uuidString), .text(String(decoding: try JSONEncoder().encode(verification), as: UTF8.self))]); try db.close()
        }
        let preview = try await f.preview(); XCTAssertEqual(preview.newEntryCount, 0)
        XCTAssertTrue(preview.reviews.contains { $0.reason == "taxon_identity_conflict" })
    }

    func testMissingDatesAreNotInventedAndPartialDatesRemainAuditable() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let undated = try await f.taxon("Undated species"), partial = try await f.taxon("Partial species")
        _ = try await f.photo(undated, owner: f.h, date: nil)
        _ = try await f.photo(partial, owner: f.h, date: nil)
        _ = try await f.observe(partial, owners: [f.h.id], date: "2020-02-29")
        let preview = try await f.preview()
        XCTAssertEqual(preview.newEntryCount, 1); XCTAssertEqual(preview.entries[0].taxonID, partial.id)
        XCTAssertEqual(preview.entries[0].state.discovery?.firstKnownOn, "2020-02-29")
        XCTAssertEqual(preview.entries[0].state.discovery?.hasUndatedEvidence, true)
        XCTAssertEqual(preview.reviews.filter { $0.reason == "missing_date" }.count, 2)
        XCTAssertNil(LifeDexEvidenceQuery.validDay("2023-02-29"))
        XCTAssertNotNil(LifeDexEvidenceQuery.validDay("2024-02-29"))
    }

    func testLegacySourceIDNameConflictDoesNotBecomeAnEntryDespiteConfirmedStatus() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Alcedo atthis")
        let account = try await f.store.createSourceAccount(SourceAccountFields(personID: f.h.id, source: .ebird, username: "isolated-legacy"))
        let checklist = try await f.store.createChecklist(ChecklistFields(sourceAccountID: account.id, submissionID: "S_LEGACY", observedOn: "2020-01-01"))
        var mapping = TaxonMappingFields(source: .ebird, originalScientificName: "Alcedo atthis")
        mapping.sourceTaxonID = "comkin1"; mapping.taxonomyVersion = "2025"; mapping.status = .confirmed; mapping.taxonID = taxon.id
        _ = try await f.store.createTaxonMapping(mapping)
        var fields = ObservationFields(observedOn: "2020-01-01"); fields.source = .ebird; fields.sourceAccountID = account.id
        fields.sourceRecordID = "S_LEGACY"; fields.sourceItemKey = "comkin1"; fields.checklistID = checklist.id
        fields.taxonID = taxon.id; fields.identificationStatus = .confirmed; fields.originalScientificName = "Egretta garzetta"; fields.originalTaxonID = "comkin1"
        fields.rawPayload = "{\"Taxonomy Version\":\"2025\"}"
        let observation = try await f.store.createObservation(fields, observerIDs: [f.h.id]); try await f.verify(.observation, observation.id)
        let preview = try await f.preview(); XCTAssertEqual(preview.newEntryCount, 0)
        XCTAssertTrue(preview.reviews.contains { $0.reason == "source_identity_conflict" })
    }

    func testConflictingCaptureAndChecklistDatesHoldNewNumbers() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Photo conflict"), b = try await f.taxon("Checklist conflict")
        let photo = try await f.photo(a, owner: f.h, verify: false)
        let db = try f.db(); try db.execute("UPDATE photos SET capture_local='2022-01-01T01:02:03' WHERE id=?", [.text(photo.id.uuidString)]); try db.close()
        try await f.verify(.photo, photo.id)
        let account = try await f.store.createSourceAccount(SourceAccountFields(personID: f.h.id, source: .ebird, username: "isolated-date-fixture"))
        let checklist = try await f.store.createChecklist(ChecklistFields(sourceAccountID: account.id, submissionID: "S_DATE_CONFLICT", observedOn: "2020-01-01"))
        var fields = ObservationFields(observedOn: "2021-01-01"); fields.source = .ebird; fields.sourceAccountID = account.id
        fields.sourceRecordID = "S_DATE_CONFLICT"; fields.sourceItemKey = "test-row"; fields.checklistID = checklist.id; fields.taxonID = b.id; fields.identificationStatus = .confirmed
        let observation = try await f.store.createObservation(fields, observerIDs: [f.h.id]); try await f.verify(.observation, observation.id)
        let preview = try await f.preview()
        XCTAssertEqual(preview.newEntryCount, 0); XCTAssertEqual(preview.reviews.filter { $0.reason == "date_conflict" }.count, 2)
    }

    func testHistoricalBackfillNeverReordersAwardedNumbers() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Original species"), b = try await f.taxon("Later species"), c = try await f.taxon("Backfilled species")
        _ = try await f.observe(a, owners: [f.h.id], date: "2020-01-01"); _ = try await f.observe(b, owners: [f.h.id], date: "2021-01-01")
        _ = try await f.apply()
        _ = try await f.observe(c, owners: [f.h.id], date: "1900-01-01"); _ = try await f.observe(a, owners: [f.h.id], date: "1800-01-01")
        _ = try await f.apply()
        let entries = try await f.store.personalLifeDex(personID: f.h.id).entries
        XCTAssertEqual(entries.map(\.taxon.id), [a.id, b.id, c.id]); XCTAssertEqual(entries.map(\.permanentNumber), [1, 2, 3])
        XCTAssertEqual(entries[0].awardedDiscovery?.firstKnownOn, "2020-01-01"); XCTAssertEqual(entries[0].state.discovery?.firstKnownOn, "1800-01-01")
    }

    func testTaxonRenameAndFamilyChangeKeepIdentityAndDoNotInvalidateEvidence() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Old name"); _ = try await f.observe(taxon, owners: f.ids); _ = try await f.apply()
        let before = try await f.store.personalLifeDex(personID: f.h.id).entries[0]
        let db = try f.db(); try db.execute("UPDATE taxa SET scientific_name='New name',family='UpdatedFamily',revision=revision+1 WHERE id=?", [.text(taxon.id.uuidString)]); try db.close()
        let after = try await f.store.personalLifeDex(personID: f.h.id).entries[0]
        XCTAssertEqual(after.id, before.id); XCTAssertEqual(after.permanentNumber, before.permanentNumber)
        XCTAssertEqual(after.taxon.fields.scientificName, "New name"); XCTAssertEqual(after.taxon.fields.lineage.family, "UpdatedFamily")
        XCTAssertTrue(after.state.observed); XCTAssertFalse(after.needsReconciliation)
        let preview = try await f.preview(); XCTAssertEqual(preview.newEntryCount, 0); XCTAssertEqual(preview.changedEntryCount, 0)
    }

    func testSplitAndMergeKeepNumbersAndQuarantineAffectedConcepts() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Original one"), b = try await f.taxon("Original two")
        _ = try await f.observe(a, owners: f.ids); _ = try await f.observe(b, owners: [f.h.id]); _ = try await f.apply()
        let before = try await f.store.personalLifeDex(personID: f.h.id).entries
        let c = try await f.taxon("Split one"), d = try await f.taxon("Split two"), e = try await f.taxon("Merged species")
        for taxon in [c, d, e] { _ = try await f.observe(taxon, owners: [f.h.id]) }
        let split = try await f.store.recordLifeDexConceptChange(kind: .split, from: [a.id], to: [c.id, d.id], reason: "Isolated concept scenario")
        let repeated = try await f.store.recordLifeDexConceptChange(kind: .split, from: [a.id], to: [d.id, c.id], reason: "Isolated concept scenario")
        XCTAssertEqual(split.id, repeated.id)
        _ = try await f.store.recordLifeDexConceptChange(kind: .merge, from: [a.id, b.id], to: [e.id], reason: "Isolated merge scenario")
        let preview = try await f.preview(); XCTAssertEqual(preview.newEntryCount, 0)
        _ = try await f.store.applyPersonalLifeDex(previewID: preview.id)
        let after = try await f.store.personalLifeDex(personID: f.h.id).entries
        XCTAssertEqual(after.map(\.id), before.map(\.id)); XCTAssertEqual(after.map(\.permanentNumber), before.map(\.permanentNumber))
        XCTAssertTrue(after.allSatisfy { $0.state.reviewReasons.contains("concept_change") })
        assertCSVEqual(try await f.store.lifeDexConceptChanges().count, 2)
    }

    func testRepetitionRestartAndBackupRestoreRetainLedgerAndAudit() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("Stable species"); _ = try await f.observe(a, owners: f.ids)
        let plan = try await f.preview(); _ = try await f.store.applyPersonalLifeDex(previewID: plan.id)
        let repeated = try await f.store.applyPersonalLifeDex(previewID: plan.id); XCTAssertTrue(repeated.wasAlreadyApplied)
        let before = try await f.store.personalLifeDex(personID: f.h.id).entries
        let noop = try await f.apply(); XCTAssertEqual(noop.preview.newEntryCount, 0); XCTAssertEqual(noop.preview.changedEntryCount, 0)
        let backup = try await f.store.createBackup(at: f.temp.url.appendingPathComponent("Backup"))
        let restored = try LibraryBackup.restore(backup, to: f.temp.url.appendingPathComponent("Restored"))
        let recovered = try await LibraryStore.openWithFamily(root: restored.root, mode: .existing)
        assertCSVEqual(try await recovered.personalLifeDex(personID: f.h.id).entries, before)
        assertCSVEqual(try await recovered.applyPersonalLifeDex(previewID: plan.id).wasAlreadyApplied, true)
        try await recovered.close(); try await f.store.close()
        let reopened = try await LibraryStore.openWithFamily(root: f.root, mode: .existing)
        assertCSVEqual(try await reopened.personalLifeDex(personID: f.h.id).entries, before)
        assertCSVEqual(try await reopened.applyPersonalLifeDex(previewID: plan.id).wasAlreadyApplied, true)
        try await reopened.close()
    }

    func testUnknownOwnersNeverFallBackToAccountOrSessionOwnership() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Unassigned species"), observation = try await f.observe(taxon, owners: [f.h.id], verify: false)
        let db = try f.db(); try db.execute("DELETE FROM observation_observers WHERE observation_id=?", [.text(observation.id.uuidString)]); try db.close()
        try await f.verify(.observation, observation.id)
        let preview = try await f.preview(); XCTAssertEqual(preview.newEntryCount, 0)
        XCTAssertEqual(preview.reviews.first?.reason, "unknown_owner"); XCTAssertNil(preview.reviews.first?.personID)
    }

    func testStalePlansAndTwoConnectionsCannotAllocateTwice() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Concurrent species"); _ = try await f.observe(taxon, owners: [f.h.id])
        let other = try await LibraryStore.openWithFamily(root: f.root, mode: .existing)
        let first = try await f.preview(), second = try await other.previewPersonalLifeDex(personIDs: f.ids)
        _ = try await f.store.applyPersonalLifeDex(previewID: first.id)
        do { _ = try await other.applyPersonalLifeDex(previewID: second.id); XCTFail("Expected stale plan") } catch LifeDexError.stalePreview { }
        assertCSVEqual(try await other.personalLifeDex(personID: f.h.id).total, 1)
        try await other.close()
    }

    func testFailedAllocationRollsBackAuditProfilesAndCounters() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let a = try await f.taxon("One species"), b = try await f.taxon("Two species")
        _ = try await f.observe(a, owners: [f.h.id]); _ = try await f.observe(b, owners: [f.h.id])
        let plan = try await f.preview(), db = try f.db(); defer { try? db.close() }
        try db.executeScript("CREATE TRIGGER fail_lifedex BEFORE INSERT ON lifedex_entries WHEN NEW.permanent_number=2 BEGIN SELECT RAISE(ABORT,'Isolated fault'); END;")
        do { _ = try await f.store.applyPersonalLifeDex(previewID: plan.id); XCTFail("Expected rollback") } catch { }
        for table in ["lifedex_profiles", "lifedex_entries", "lifedex_runs"] { XCTAssertTrue(try db.query("SELECT * FROM " + table).isEmpty) }
        try db.execute("DROP TRIGGER fail_lifedex")
        _ = try await f.store.applyPersonalLifeDex(previewID: plan.id)
        assertCSVEqual(try await f.store.personalLifeDex(personID: f.h.id).entries.map(\.permanentNumber), [1, 2])
    }

    func testDatabaseRejectsRenumberDeletionAndSequenceRewind() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Immutable species"); _ = try await f.observe(taxon, owners: [f.h.id]); _ = try await f.apply()
        let db = try f.db(); defer { try? db.close() }
        for sql in ["UPDATE lifedex_entries SET permanent_number=8", "DELETE FROM lifedex_entries", "UPDATE lifedex_profiles SET next_number=1", "DELETE FROM lifedex_runs", "DELETE FROM lifedex_events", "DELETE FROM lifedex_profiles"] { XCTAssertThrowsError(try db.execute(sql), sql) }
        XCTAssertEqual(try db.query("SELECT permanent_number FROM lifedex_entries")[0].integer("permanent_number"), 1)
    }

    func testEvidenceOwnerChangeRequiresReviewAndNeverTransfersOldNumber() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Ownership species"), photo = try await f.photo(taxon, owner: f.h)
        _ = try await f.apply()
        let db = try f.db(); try db.execute("UPDATE photos SET rating=5,is_featured=1 WHERE id=?", [.text(photo.id.uuidString)]); try db.close()
        assertCSVEqual(try await f.store.personalLifeDex(personID: f.h.id).entries[0].state.photographed, true)
        let changed = try f.db(); try changed.execute("UPDATE photos SET photographer_person_id=? WHERE id=?", [.text(f.w.id.uuidString), .text(photo.id.uuidString)]); try changed.close()
        let preview = try await f.preview(); XCTAssertEqual(preview.newEntryCount, 0)
        XCTAssertTrue(preview.reviews.contains { $0.reason == "evidence_changed_since_review" })
        try await f.verify(.photo, photo.id); _ = try await f.apply()
        let h = try await f.store.personalLifeDex(personID: f.h.id), w = try await f.store.personalLifeDex(personID: f.w.id)
        XCTAssertEqual(h.entries[0].permanentNumber, 1); XCTAssertFalse(h.entries[0].state.photographed)
        XCTAssertEqual(w.entries[0].permanentNumber, 1); XCTAssertTrue(w.entries[0].state.photographed); XCTAssertFalse(w.entries[0].state.observed)
        assertCSVEqual(try await f.store.observations().count, 0)
    }
}

extension PersonalLifeDexTests {
    /// eBird re-identifies a sighting: the new species takes the number its old species was given for it, and the
    /// newest number, given to the new species a moment ago, is given back. The ledger's guards are back afterwards.
    func testAReidentifiedSightingCarriesItsNumberToTheNewSpecies() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let first = try await f.taxon("Alpha species"), old = try await f.taxon("Accipiter gularis"), new = try await f.taxon("Accipiter nisus")
        _ = try await f.observe(first, owners: [f.h.id], date: "2020-01-01")
        let sighting = try await f.observe(old, owners: [f.h.id], date: "2021-01-01")
        _ = try await f.apply()
        // The import changes the record's species; it is checked again and the new species is numbered 3.
        do { let db = try f.db(); defer { try? db.close() }
             try db.execute("UPDATE observations SET taxon_id=?, revision=revision+1 WHERE id=?", [.text(new.id.uuidString), .text(sighting.id.uuidString)]) }
        try await f.verify(.observation, sighting.id)
        _ = try await f.apply()
        var entries = try await f.store.personalLifeDex(personID: f.h.id).entries
        XCTAssertEqual(entries.map(\.permanentNumber), [1, 2, 3])
        let found = try await f.store.lifeDexReidentifications()
        XCTAssertEqual(found.count, 1)
        let item = try XCTUnwrap(found.first)
        XCTAssertEqual(item.keptNumber, 2); XCTAssertEqual(item.releasedNumber, 3); XCTAssertEqual(item.toTaxonID, new.id)
        try await f.store.applyLifeDexReidentification(item, reason: "eBird 中改鉴定")
        entries = try await f.store.personalLifeDex(personID: f.h.id).entries
        XCTAssertEqual(entries.map(\.permanentNumber), [1, 2])
        XCTAssertEqual(entries.last?.taxon.id, new.id); XCTAssertFalse(entries.contains { $0.taxon.id == old.id })
        let again = try await f.store.lifeDexReidentifications()
        XCTAssertTrue(again.isEmpty)
        let db = try f.db(); defer { try? db.close() }
        XCTAssertEqual(try db.query("SELECT next_number FROM lifedex_profiles WHERE person_id=?", [.text(f.h.id.uuidString)])[0].integer("next_number"), 3)
        XCTAssertEqual(try db.query("SELECT count(*) AS n FROM lifedex_reidentifications")[0].integer("n"), 1)
        // The guards are in force again: no number may be deleted or changed by hand.
        XCTAssertThrowsError(try db.execute("DELETE FROM lifedex_entries"))
        XCTAssertThrowsError(try db.execute("UPDATE lifedex_entries SET permanent_number=9 WHERE permanent_number=2"))
        XCTAssertThrowsError(try db.execute("UPDATE lifedex_profiles SET next_number=1"))
        XCTAssertThrowsError(try db.execute("DELETE FROM lifedex_reidentifications"))
        // A later species is numbered 3 again.
        let later = try await f.taxon("Gamma species"); _ = try await f.observe(later, owners: [f.h.id], date: "2022-01-01"); _ = try await f.apply()
        let numbers = try await f.store.personalLifeDex(personID: f.h.id).entries.map(\.permanentNumber)
        XCTAssertEqual(numbers, [1, 2, 3])
    }

    /// Nothing is carried over when the new species was not given the newest number, or the old species keeps a record.
    func testNoCarryOverWhenTheOldSpeciesStillHasARecordOrALaterNumberExists() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let old = try await f.taxon("Accipiter gularis"), new = try await f.taxon("Accipiter nisus"), other = try await f.taxon("Other species")
        let sighting = try await f.observe(old, owners: [f.h.id], date: "2021-01-01")
        _ = try await f.observe(old, owners: [f.h.id], date: "2021-02-01")
        _ = try await f.apply()
        do { let db = try f.db(); defer { try? db.close() }
             try db.execute("UPDATE observations SET taxon_id=?, revision=revision+1 WHERE id=?", [.text(new.id.uuidString), .text(sighting.id.uuidString)]) }
        try await f.verify(.observation, sighting.id); _ = try await f.apply()
        var found = try await f.store.lifeDexReidentifications()
        XCTAssertTrue(found.isEmpty, "the old species still has its second record")
        _ = try await f.observe(other, owners: [f.h.id], date: "2022-01-01"); _ = try await f.apply()
        found = try await f.store.lifeDexReidentifications()
        XCTAssertTrue(found.isEmpty)
    }
}

/// Admission keeps the number itself when eBird re-identifies a sighting, so no later species can come between.
final class LifeDexCarryOverTests: XCTestCase {
    private func entries(_ f: LifeDexFixture) async throws -> [Int: String] {
        try await Dictionary(uniqueKeysWithValues: f.store.personalLifeDex(personID: f.h.id).entries.map { ($0.permanentNumber, $0.taxon.fields.scientificName) })
    }
    private func admit(_ f: LifeDexFixture) async throws { _ = try await f.store.autoAdmitLifeDex(personIDs: f.ids) }
    private func reidentify(_ f: LifeDexFixture, _ sighting: Observation, as taxon: Taxon?) throws {
        let db = try f.db(); defer { try? db.close() }
        try db.execute("UPDATE observations SET taxon_id=?, identification_status=?, revision=revision+1 WHERE id=?",
                       [.optional(taxon?.id.uuidString), .text(taxon == nil ? "unidentified" : "confirmed"), .text(sighting.id.uuidString)])
    }

    func testTheNewNameKeepsTheNumberWhateverElseIsNew() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let old = try await f.taxon("Accipiter gularis"), other = try await f.taxon("Larus vegae"), new = try await f.taxon("Accipiter nisus"), goshawk = try await f.taxon("Astur gentilis")
        let sighting = try await f.observe(old, owners: [f.h.id], date: "2026-12-02"); _ = try await f.observe(other, owners: [f.h.id], date: "2026-12-03"); try await admit(f)
        var now = try await entries(f); XCTAssertEqual(now, [1: "Accipiter gularis", 2: "Larus vegae"])
        // The same file re-identifies one bird and brings another, seen earlier even.
        try reidentify(f, sighting, as: new); _ = try await f.observe(goshawk, owners: [f.h.id], date: "2026-11-01"); try await admit(f)
        now = try await entries(f); XCTAssertEqual(now, [1: "Accipiter nisus", 2: "Larus vegae", 3: "Astur gentilis"])
        let page = try await f.store.personalLifeDex(personID: f.h.id); XCTAssertEqual(page.nextNumber, 4); XCTAssertEqual(page.entries[0].awardedDiscovery?.firstKnownOn, "2026-12-02")
        let kept = try await f.store.lifeDexCarryOvers(); XCTAssertEqual(kept.map(\.number), [1]); XCTAssertEqual(kept.first?.from.id, old.id); XCTAssertEqual(kept.first?.to.id, new.id); XCTAssertEqual(kept.first?.personID, f.h.id)
        // Nothing more to do, the ledger guarded as before, a copy of the database kept from before.
        try await admit(f); let again = try await f.store.lifeDexCarryOvers(); XCTAssertEqual(again.count, 1)
        let db = try f.db(); defer { try? db.close() }
        XCTAssertThrowsError(try db.execute("UPDATE lifedex_entries SET taxon_id=? WHERE permanent_number=2", [.text(old.id.uuidString)])); XCTAssertThrowsError(try db.execute("DELETE FROM lifedex_entries"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.root.appendingPathComponent("Snapshots").path).filter { $0.contains("reidentification") }.count, 1)
        // Put back in eBird: the number goes back with the sighting.
        try reidentify(f, sighting, as: old); try await admit(f); now = try await entries(f); XCTAssertEqual(now[1], "Accipiter gularis"); XCTAssertEqual(now.count, 3)
    }

    /// The new name waits to be matched while other new species are numbered: it still finds its number.
    func testANameMatchedLaterStillKeepsTheNumber() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let old = try await f.taxon("Accipiter gularis"), new = try await f.taxon("Accipiter nisus"), goshawk = try await f.taxon("Astur gentilis")
        let sighting = try await f.observe(old, owners: [f.h.id], date: "2026-12-02"); try await admit(f)
        try reidentify(f, sighting, as: nil); _ = try await f.observe(goshawk, owners: [f.h.id], date: "2026-12-13"); try await admit(f)
        var now = try await entries(f); XCTAssertEqual(now, [1: "Accipiter gularis", 2: "Astur gentilis"])
        try reidentify(f, sighting, as: new); try await admit(f)
        now = try await entries(f); XCTAssertEqual(now, [1: "Accipiter nisus", 2: "Astur gentilis"])
    }

    /// A new number as ever when the old species keeps a record, when the new one stands on another record, and when the
    /// old species' records went to two species.
    func testANewNumberWhenItIsNotThatOneSighting() async throws {
        do { let f = try await LifeDexFixture(); defer { f.temp.remove() }
            let old = try await f.taxon("Accipiter gularis"), new = try await f.taxon("Accipiter nisus"), one = try await f.observe(old, owners: [f.h.id], date: "2021-01-01"); _ = try await f.observe(old, owners: [f.h.id], date: "2021-02-01"); try await admit(f)
            try reidentify(f, one, as: new); try await admit(f)
            let now = try await entries(f); XCTAssertEqual(now, [1: "Accipiter gularis", 2: "Accipiter nisus"]) }
        do { let f = try await LifeDexFixture(); defer { f.temp.remove() }
            let old = try await f.taxon("Accipiter gularis"), new = try await f.taxon("Accipiter nisus"), one = try await f.observe(old, owners: [f.h.id], date: "2021-01-01"); try await admit(f)
            try reidentify(f, one, as: nil); _ = try await f.observe(new, owners: [f.h.id], date: "2021-03-01"); try await admit(f)
            let now = try await entries(f); XCTAssertEqual(now, [1: "Accipiter gularis", 2: "Accipiter nisus"]) }
        do { let f = try await LifeDexFixture(); defer { f.temp.remove() }
            let old = try await f.taxon("Accipiter gularis"), new = try await f.taxon("Accipiter nisus"), goshawk = try await f.taxon("Astur gentilis")
            let one = try await f.observe(old, owners: [f.h.id], date: "2021-01-01"), two = try await f.observe(old, owners: [f.h.id], date: "2021-01-02"); try await admit(f)
            try reidentify(f, one, as: new); try reidentify(f, two, as: goshawk); try await admit(f)
            let now = try await entries(f), kept = try await f.store.lifeDexCarryOvers(); XCTAssertEqual(now, [1: "Accipiter gularis", 2: "Accipiter nisus", 3: "Astur gentilis"]); XCTAssertEqual(kept, []) }
    }
}

private struct LifeDexFixture {
    let temp: TemporaryDirectory
    let root: URL
    let store: LibraryStore
    let h: Person
    let w: Person
    var ids: [UUID] { [h.id, w.id] }
    init() async throws {
        temp = try TemporaryDirectory(); root = temp.url.appendingPathComponent("Library")
        store = try await LibraryStore.openWithFamily(root: root)
        let people = try await store.snapshot().people
        h = people.first { $0.photographerCode == "HC" }!; w = people.first { $0.photographerCode == "WC" }!
    }
    func db() throws -> SQLiteConnection { try SQLiteConnection(url: root.appendingPathComponent("atlas.sqlite")) }
    func taxon(_ name: String, source: String = "manual", rank: TaxonRank = .species, id: UUID? = nil) async throws -> Taxon {
        var fields = TaxonFields(scientificName: name); fields.status = .accepted; fields.rank = rank; fields.classificationSource = source
        if let id {
            let db = try db(); defer { try? db.close() }
            return try await ArchiveRepository.insert(fields, into: db, origin: store.snapshot().manifest.originDeviceID, id: id)
        }
        return try await store.createTaxon(fields)
    }
    func observe(_ taxon: Taxon, owners: [UUID], date: String = "2020-01-01", verify: Bool = true) async throws -> Observation {
        var fields = ObservationFields(observedOn: date); fields.taxonID = taxon.id; fields.identificationStatus = .confirmed; fields.count = .exact(1)
        let observation = try await store.createObservation(fields, observerIDs: owners)
        if verify { try await self.verify(.observation, observation.id) }; return observation
    }
    func photo(_ taxon: Taxon, owner: Person, date: String? = "2020:01:02 03:04:05", status: AssociationStatus = .confirmed, verify: Bool = true) async throws -> Photo {
        let source = temp.url.appendingPathComponent("Sources/" + UUID().uuidString + ".jpg")
        let color = UInt8((try await store.readyPhotos().count * 31 + 17) % 250)
        try JPEGFixture.write(source, color: color, date: date)
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(source)); draft.photographerID = owner.id
        let imported = try await store.importJPEGs([draft]); XCTAssertEqual(imported.imported, 1)
        let photos = try await store.readyPhotos()
        let photo = try XCTUnwrap(photos.first { $0.fields.sha256 == draft.source.sha256 })
        _ = try await store.associatePhotoWithTaxon(PhotoTaxonFields(photoID: photo.id, taxonID: taxon.id, status: status))
        if verify { try await self.verify(.photo, photo.id) }; return photo
    }
    func verify(_ kind: LifeDexEvidenceKind, _ id: UUID) async throws {
        _ = try await store.assessLifeDexEvidence([LifeDexEvidenceSelection(kind: kind, recordID: id)], disposition: .verified, reason: "Explicit fictional evidence in isolated unit test")
    }
    func preview() async throws -> LifeDexPreview { try await store.previewPersonalLifeDex(personIDs: ids) }
    func apply() async throws -> LifeDexApplyReceipt { try await store.applyPersonalLifeDex(previewID: preview().id) }
}
