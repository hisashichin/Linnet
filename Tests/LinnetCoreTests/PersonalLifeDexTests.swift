import Foundation
import XCTest
@testable import LinnetCore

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
        XCTAssertEqual(h.entries.map(\.number), [1, 2]); XCTAssertEqual(w.entries.map(\.number), [1, 2])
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

    func testTaxonRenameAndFamilyChangeKeepIdentityAndDoNotInvalidateEvidence() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let taxon = try await f.taxon("Old name"); _ = try await f.observe(taxon, owners: f.ids); _ = try await f.apply()
        let before = try await f.store.personalLifeDex(personID: f.h.id).entries[0]
        let db = try f.db(); try db.execute("UPDATE taxa SET scientific_name='New name',family='UpdatedFamily',revision=revision+1 WHERE id=?", [.text(taxon.id.uuidString)]); try db.close()
        let after = try await f.store.personalLifeDex(personID: f.h.id).entries[0]
        XCTAssertEqual(after.id, before.id); XCTAssertEqual(after.number, before.number)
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
        XCTAssertEqual(after.map(\.id), before.map(\.id)); XCTAssertEqual(after.map(\.number), before.map(\.number))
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
        assertCSVEqual(try await f.store.personalLifeDex(personID: f.h.id).entries.map(\.number), [1, 2])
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
        XCTAssertEqual(h.total, 0, "the photo is another's now")
        XCTAssertEqual(w.entries[0].number, 1); XCTAssertTrue(w.entries[0].state.photographed); XCTAssertFalse(w.entries[0].state.observed)
        assertCSVEqual(try await f.store.observations().count, 0)
    }
}

/// The numbers are the order the species were first seen in, as they stand now.
final class LifeDexNumberTests: XCTestCase {
    private func numbers(_ f: LifeDexFixture) async throws -> [Int: String] {
        _ = try await f.store.autoAdmitLifeDex(personIDs: f.ids)
        return try await Dictionary(uniqueKeysWithValues: f.store.personalLifeDex(personID: f.h.id).entries.map { ($0.number, $0.taxon.fields.scientificName) })
    }
    private func change(_ f: LifeDexFixture, _ sighting: Observation, _ sql: String, _ values: [SQLiteValue]) throws {
        let db = try f.db(); defer { try? db.close() }
        try db.execute("UPDATE observations SET \(sql), revision=revision+1 WHERE id=?", values + [.text(sighting.id.uuidString)])
    }

    /// What an admission leaves behind is as large as what it changed, not as the atlas: written whole each time, a library
    /// of 600 species grew by 6.5 MB with every photo identified.
    func testAnAdmissionKeepsOnlyWhatItChanged() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let heron = try await f.taxon("Ardea cinerea"), egret = try await f.taxon("Ardea alba"), kite = try await f.taxon("Milvus migrans")
        func species() throws -> [Set<UUID>] {
            let db = try f.db(); defer { try? db.close() }
            return try db.query("SELECT plan_json,receipt_json FROM lifedex_runs ORDER BY rowid").map { row in
                let plan = try JSONDecoder().decode(LifeDexPreview.self, from: Data(row.string("plan_json").utf8))
                XCTAssertEqual(try JSONDecoder().decode(LifeDexApplyReceipt.self, from: Data(row.string("receipt_json").utf8)).preview, plan)
                return Set(plan.entries.map(\.taxonID))
            }
        }
        _ = try await f.observe(heron, owners: [f.h.id], date: "2020-01-01"); _ = try await f.observe(egret, owners: [f.h.id], date: "2021-01-01")
        _ = try await numbers(f); XCTAssertEqual(try species(), [[heron.id, egret.id]])
        _ = try await f.observe(kite, owners: [f.h.id], date: "2022-01-01"); _ = try await numbers(f)
        _ = try await f.observe(heron, owners: [f.h.id], date: "2019-01-01"); let now = try await numbers(f)
        XCTAssertEqual(try species(), [[heron.id, egret.id], [kite.id], [heron.id]], "new, then changed, and nothing of the others")
        XCTAssertEqual(now, [1: "Ardea cinerea", 2: "Ardea alba", 3: "Milvus migrans"])
    }

    /// The evidence is read whole once and then follows what changes in the library, record by record. Whatever is done, and
    /// in whatever order, it is what a whole reading gives; and confirming a photo does not read everything again.
    func testTheKeptEvidenceFollowsEveryChange() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        var taxa: [Taxon] = []; for name in ["Ardea cinerea", "Ardea alba", "Milvus migrans", "Anas crecca", "Podiceps nigricollis"] { taxa.append(try await f.taxon(name)) }
        for (index, taxon) in (taxa + taxa).enumerated() { _ = try await f.observe(taxon, owners: index % 3 == 0 ? f.ids : [f.h.id], date: "20\(10 + index)-05-01", verify: index % 2 == 0) }
        for taxon in taxa.prefix(4) { _ = try await f.photo(taxon, owner: f.h, verify: false) }
        for seed in 1...3 as ClosedRange<UInt64> {
            let result = try await f.store.wander(150, seed: seed, people: f.ids, taxa: taxa.map(\.id))
            XCTAssertEqual(result.wrong, []); XCTAssertGreaterThan(result.followed, 100); XCTAssertGreaterThan(result.whole, 0, "a member's or a species' change is read from the start")
        }
        // Another connection's writes are not reported to this one: everything is read again.
        let db = try f.db(); defer { try? db.close() }
        try db.execute("UPDATE observations SET observed_on='1999-01-01'"); let after = try await f.store.keptEvidence(f.ids)
        XCTAssertEqual(after.followed, 0); XCTAssertEqual(after.wrong, [])
    }

    func testASightingOfLongAgoAddedLaterMovesThoseAfterIt() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let heron = try await f.taxon("Ardea cinerea"), egret = try await f.taxon("Ardea alba"), kite = try await f.taxon("Milvus migrans")
        _ = try await f.observe(heron, owners: [f.h.id], date: "2020-01-01"); _ = try await f.observe(egret, owners: [f.h.id], date: "2021-01-01")
        var now = try await numbers(f); XCTAssertEqual(now, [1: "Ardea cinerea", 2: "Ardea alba"])
        let old = try await f.observe(kite, owners: [f.h.id], date: "2019-05-05"); now = try await numbers(f); XCTAssertEqual(now, [1: "Milvus migrans", 2: "Ardea cinerea", 3: "Ardea alba"])
        // Seen earlier than first noted: it moves up itself.
        _ = try await f.observe(egret, owners: [f.h.id], date: "2018-01-01"); now = try await numbers(f); XCTAssertEqual(now, [1: "Ardea alba", 2: "Milvus migrans", 3: "Ardea cinerea"])
        let joint = try await f.store.jointLifeDex(personIDs: [f.h.id]); XCTAssertEqual(joint.first { $0.id == heron.id }?.personalEntries.first?.formattedNumber, "No. 0003")
        // Withdrawn, a species is out of the count and leaves no gap; restored, it is back in its place.
        try await f.store.withdrawObservations([old.id], reason: "Isolated withdrawal"); now = try await numbers(f); XCTAssertEqual(now, [1: "Ardea alba", 2: "Ardea cinerea"])
        let gone = try await f.store.jointLifeDex(personIDs: [f.h.id]); XCTAssertFalse(gone.contains { $0.id == kite.id })
        try await f.store.restoreWithdrawnObservations([old.id]); now = try await numbers(f); XCTAssertEqual(now[2], "Milvus migrans"); XCTAssertEqual(now.count, 3)
    }

    /// First seen on one day: by the time of the checklist, then in eBird's order, never by chance.
    func testSpeciesOfOneDayFollowTheClockThenEBirdsOrder() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let account = try await f.store.createSourceAccount(SourceAccountFields(personID: f.h.id, source: .inaturalist, username: "fixture"))
        func note(_ name: String, _ time: String?, order: Int?) async throws {
            let sighting = try await f.observe(f.taxon(name), owners: [f.h.id], date: "2024-03-14", verify: false)
            try change(f, sighting, "observed_time=?, source='inaturalist', source_account_id=?, source_record_id=?, raw_payload=?", [.optional(time), .text(account.id.uuidString), .text(name), .text(order.map { "{\"Taxonomic Order\":\"\($0)\"}" } ?? "{}")])
        }
        try await note("Aves prima", "09:20", order: 5); try await note("Aves secunda", "08:46", order: 900); try await note("Aves tertia", "08:46", order: 30); try await note("Aves quarta", nil, order: 1)
        _ = try await f.photo(f.taxon("Aves quinta"), owner: f.h, date: "2024:03:14 08:50:10", verify: false)
        let now = try await numbers(f); XCTAssertEqual(now, [1: "Aves tertia", 2: "Aves secunda", 3: "Aves quinta", 4: "Aves prima", 5: "Aves quarta"])
    }

    /// eBird re-identifies a sighting: its new species stands where the old one stood, whatever else is new.
    func testASightingReidentifiedKeepsItsPlace() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let old = try await f.taxon("Accipiter gularis"), new = try await f.taxon("Accipiter nisus"), gull = try await f.taxon("Larus vegae")
        let sighting = try await f.observe(old, owners: [f.h.id], date: "2026-12-02"); _ = try await f.observe(gull, owners: [f.h.id], date: "2026-12-03")
        var now = try await numbers(f); XCTAssertEqual(now, [1: "Accipiter gularis", 2: "Larus vegae"])
        try change(f, sighting, "taxon_id=?", [.text(new.id.uuidString)]); now = try await numbers(f); XCTAssertEqual(now, [1: "Accipiter nisus", 2: "Larus vegae"])
        try change(f, sighting, "taxon_id=?", [.text(old.id.uuidString)]); now = try await numbers(f); XCTAssertEqual(now, [1: "Accipiter gularis", 2: "Larus vegae"])
    }

    /// A slip taken back leaves neither the species nor a gap.
    func testAnUndoneIdentificationLeavesNoGap() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let known = try await f.taxon("Alcedo atthis"), slip = try await f.taxon("Avis erronea"), later = try await f.taxon("Avis altera")
        let photo = try await f.photo(known, owner: f.h, date: "2026:01:01 08:00:00", verify: false); _ = try await f.photo(known, owner: f.h, date: "2026:02:01 08:00:00", verify: false)
        _ = try await f.observe(later, owners: [f.h.id], date: "2026-01-20")
        let done = try await f.store.identifyPhotos([f.store.photoDetail(id: photo.id).editToken], as: slip.id, keepingOthers: false)
        var now = try await numbers(f); XCTAssertEqual(now, [1: "Avis erronea", 2: "Avis altera", 3: "Alcedo atthis"])
        try await f.store.undoIdentification(done); now = try await numbers(f); XCTAssertEqual(now, [1: "Alcedo atthis", 2: "Avis altera"])
    }

    /// A photo's file not found is a question, not the end of the sighting: the species keeps its place meanwhile, without being counted or showing a number.
    func testASpeciesWaitingForAnAnswerKeepsItsPlace() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let photo = try await f.photo(f.taxon("Ardea cinerea"), owner: f.h, date: "2020:01:01 08:00:00", verify: false); _ = try await f.observe(f.taxon("Ardea alba"), owners: [f.h.id], date: "2021-01-01", verify: false)
        var now = try await numbers(f); XCTAssertEqual(now, [1: "Ardea cinerea", 2: "Ardea alba"])
        do { let db = try f.db(); defer { try? db.close() }; try db.execute("UPDATE photos SET file_state='missing' WHERE id=?", [.text(photo.id.uuidString)]) }
        now = try await numbers(f); XCTAssertEqual(now, [1: "Ardea cinerea", 2: "Ardea alba"])
        let asked = try await questions(f), page = try await f.store.personalLifeDex(personID: f.h.id)
        XCTAssertEqual(asked.map(\.kind), [.photoMissing]); XCTAssertEqual(asked.count, 1); XCTAssertNil(asked.first?.number); XCTAssertEqual(page.entries.map(\.counts), [false, true])
    }

    // MARK: What is left to ask (待核对)

    private func questions(_ f: LifeDexFixture, admit: Bool = true) async throws -> [LifeDexQuestion] {
        if admit { _ = try await f.store.autoAdmitLifeDex(personIDs: f.ids) }
        return try await f.store.lifeDexOverview(personIDs: f.ids, reviewPersonIDs: f.ids).questions
    }
    func testAPhotoWithoutATimeIsAskedAboutUntilOneDatedRecordCounts() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let heron = try await f.taxon("Ardea cinerea"), photo = try await f.photo(heron, owner: f.h, date: nil, verify: false)
        var asked = try await questions(f)
        XCTAssertEqual(asked.map(\.kind), [.captureTimeMissing]); XCTAssertEqual(asked.first?.photoID, photo.id); XCTAssertNil(asked.first?.number); XCTAssertEqual(asked.first?.personID, f.h.id)
        _ = try await f.observe(heron, owners: [f.h.id], date: "2021-02-03", verify: false)
        asked = try await questions(f); XCTAssertEqual(asked, [], "another record dates the species")
    }
    func testGivingThePhotoItsTimeSettlesTheQuestionAndNumbersTheSpecies() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let photo = try await f.photo(f.taxon("Ardea cinerea"), owner: f.h, date: nil, verify: false)
        let before = try await questions(f); XCTAssertEqual(before.count, 1)
        var edit = PhotoEdit(); edit.correctedCaptureLocal = .set("2021-02-03T04:05:06")
        _ = try await f.store.editPhotos([f.store.photoDetail(id: photo.id).editToken], edit: edit)
        let after = try await questions(f), page = try await f.store.personalLifeDex(personID: f.h.id)
        XCTAssertEqual(after, []); XCTAssertEqual(page.entries.map(\.number), [1]); XCTAssertEqual(page.entries.first?.state.discovery?.firstKnownOn, "2021-02-03")
    }
    func testTwoCaptureDatesAMissingFileAndAChangedTaxonomyEachSayWhy() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let names = ["Ardea alba", "Ardea cinerea", "Ardea purpurea"]
        var photos: [Photo] = [], taxa: [Taxon] = []
        for name in names { let taxon = try await f.taxon(name); taxa.append(taxon); photos.append(try await f.photo(taxon, owner: f.h, verify: false)) }
        let db = try f.db(); defer { try? db.close() }
        try db.execute("UPDATE photos SET original_exif_datetime='2019:05:05 03:04:05' WHERE id=?", [.text(photos[0].id.uuidString)])
        try db.execute("UPDATE photos SET file_state='missing' WHERE id=?", [.text(photos[1].id.uuidString)])
        _ = try await f.store.recordLifeDexConceptChange(kind: .split, from: [taxa[2].id], to: [f.taxon("Ardea one").id, f.taxon("Ardea two").id], reason: "Isolated split")
        let asked = try await questions(f)
        XCTAssertEqual(asked.map(\.taxon.fields.scientificName), names); XCTAssertEqual(asked.map(\.kind), [.captureDateConflict, .photoMissing, .taxonomyChanged])
        XCTAssertEqual(asked.map(\.photoID), [photos[0].id, photos[1].id, nil])
    }
    /// While eBird's change waits for an answer, a numbered species shows what it has; a new one gets no number.
    func testAChangedTaxonomyKeepsTheRecordsOfANumberedSpecies() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let heron = try await f.taxon("Ardea cinerea"), egret = try await f.taxon("Ardea alba")
        _ = try await f.observe(heron, owners: [f.h.id], date: "2021-02-03", verify: false); let photo = try await f.photo(heron, owner: f.h, date: "2021:02:04 03:04:05", verify: false)
        let before = try await questions(f); XCTAssertEqual(before, [])
        _ = try await f.store.recordLifeDexConceptChange(kind: .merge, from: [heron.id, egret.id], to: [f.taxon("Ardea one").id], reason: "Isolated merge")
        _ = try await f.observe(heron, owners: [f.h.id], date: "2021-02-05", verify: false); _ = try await f.observe(egret, owners: [f.h.id], date: "2021-02-06", verify: false)
        let asked = try await questions(f), page = try await f.store.personalLifeDex(personID: f.h.id), summary = try await f.store.speciesActivitySummary(taxonID: heron.id, scope: .person(f.h.id))
        XCTAssertEqual(asked.map(\.kind), [.taxonomyChanged, .taxonomyChanged]); XCTAssertEqual(asked.map(\.number), [nil, 1])
        XCTAssertEqual(page.entries.count, 1); XCTAssertEqual(page.entries.first?.state.discovery?.firstKnownOn, "2021-02-03"); XCTAssertEqual(page.entries.first?.representativePhoto?.id, photo.id)
        XCTAssertEqual(summary.observationCount, 2); XCTAssertEqual(summary.personalPhotoCount, 1)
    }
    func testASpeciesWhoseRecordsAreAllWithdrawnAsksNothing() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        let heron = try await f.taxon("Ardea cinerea"), seen = try await f.observe(heron, owners: [f.h.id], verify: false)
        let before = try await questions(f); XCTAssertEqual(before, [])
        try await f.store.withdrawObservations([seen.id], reason: "Isolated withdrawal")
        let after = try await questions(f), page = try await f.store.personalLifeDex(personID: f.h.id); XCTAssertEqual(after, []); XCTAssertEqual(page.total, 0)
    }
    func testANameAboveSpeciesLevelIsNotAskedAbout() async throws {
        let f = try await LifeDexFixture(); defer { f.temp.remove() }
        _ = try await f.observe(f.taxon("Ardea", rank: .genus), owners: [f.h.id], verify: false)
        let asked = try await questions(f); XCTAssertEqual(asked, [])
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

/// The same numbers from the same seed.
private struct SeededDice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15; var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31)
    }
}
private extension LibraryStore {
    /// What the kept evidence says otherwise than a whole reading of the library as it is now.
    func keptEvidence(_ people: [UUID]) throws -> (followed: Int, wrong: [String]) {
        let db = try connection(), people = Set(people)
        let kept = try db.readTransaction { try lifeDexEvidence(people, database: db) }, whole = try LifeDexEvidenceQuery(database: db, personIDs: people)
        let same: [(String, Bool)] = [("states", kept.states == whole.states), ("times", kept.firstTimes == whole.firstTimes), ("orders", kept.eBirdOrders == whole.eBirdOrders),
            ("reviews", kept.reviews == whole.reviews), ("reviewable", kept.provenanceReviewable == whole.provenanceReviewable), ("unverified", kept.unverified == whole.unverified),
            ("problems", kept.taxonProblems == whole.taxonProblems), ("photos", kept.photos == whole.photos), ("people", kept.people == whole.people), ("taxa", kept.taxa == whole.taxa)]
        return (lifeDexEvidenceReads[0].followed, same.filter { !$0.1 }.map(\.0))
    }
    /// Does `steps` things picked at random, comparing after each.
    func wander(_ steps: Int, seed: UInt64, people: [UUID], taxa: [UUID]) throws -> (followed: Int, whole: Int, wrong: [String]) {
        var dice = SeededDice(state: seed), followed = 0, whole = 0, wrong: [String] = [], before = 0
        for index in 0..<steps {
            let step = Int.random(in: 0..<30, using: &dice)
            do { try wanderStep(step, people: people, taxa: taxa, &dice) } catch { wrong.append("\(index): step \(step), \(error)") }
            let now = try keptEvidence(people)
            if now.followed > before { followed += 1 } else if now.followed < before { whole += 1 }
            before = now.followed; wrong += now.wrong.map { "\(index): step \(step), \($0)" }
        }
        return (followed, whole, wrong)
    }
    private func wanderStep(_ step: Int, people: [UUID], taxa: [UUID], _ dice: inout SeededDice) throws {
        let db = try connection(), taxon = taxa.randomElement(using: &dice)!, day = "20\(Int.random(in: 10...26, using: &dice))-0\(Int.random(in: 1...9, using: &dice))-11"
        func one(_ sql: String) throws -> UUID? { try db.query(sql).randomElement(using: &dice)?.uuid("id") }
        let photo = try one("SELECT id FROM photos WHERE deleted_at IS NULL"), record = try one("SELECT id FROM observations WHERE deleted_at IS NULL")
        func edit(_ id: UUID?, _ change: (inout PhotoEdit) -> Void) throws { guard let id else { return }; var edit = PhotoEdit(); change(&edit); try editPhotos([photoDetail(id: id).editToken], edit: edit) }
        func write(_ sql: String, _ id: UUID?) throws { try db.transaction { try db.execute(sql, [.optional(id)]) } }
        switch step {
        case 0, 1, 2: if let photo { _ = try identifyPhotos([photoDetail(id: photo).editToken], as: taxon, status: step == 2 ? .candidate : .confirmed, keepingOthers: step == 1) }
        case 3: if let photo { let done = try identifyPhotos([photoDetail(id: photo).editToken], as: taxon, keepingOthers: false); _ = try keptEvidence(people); try undoIdentification(done) }
        case 4: try edit(photo) { $0.nonBird = .set(true) }
        case 5: try edit(one("SELECT id FROM photos WHERE deleted_at IS NULL AND id IN (SELECT photo_id FROM photo_non_birds)")) { $0.nonBird = .set(false) }
        case 6: try edit(photo) { $0.rating = .set(4); $0.featured = .set(true) }
        case 7: try edit(photo) { $0.correctedCaptureLocal = .set(day + "T07:12:00") }
        case 8: if let photo { _ = try removePhotos([photoDetail(id: photo).editToken], reason: "Isolated removal") }
        case 9: if let id = try one("SELECT id FROM photos WHERE deleted_at IS NOT NULL") { try restoreRemovedPhotos([id]) }
        case 10: if let record { try withdrawObservations([record], reason: "Isolated withdrawal") }
        case 11: if let id = try one("SELECT id FROM observations WHERE deleted_at IS NOT NULL") { try restoreWithdrawnObservations([id]) }
        case 12: var fields = ObservationFields(observedOn: day); fields.taxonID = taxon; fields.identificationStatus = .confirmed; fields.count = .exact(1); _ = try createObservation(fields, observerIDs: [people.randomElement(using: &dice)!])
        case 13: try write("UPDATE observations SET observed_time='07:15' WHERE id=?", record)
        case 14: try write("UPDATE observations SET taxon_id='\(taxon.uuidString)' WHERE id=?", record)
        case 15: try write("UPDATE observations SET identification_status=CASE identification_status WHEN 'confirmed' THEN 'candidate' ELSE 'confirmed' END WHERE id=?", record)
        case 16: try write("UPDATE observation_observers SET deleted_at=CASE WHEN deleted_at IS NULL THEN '2026-01-01T00:00:00.000Z' END WHERE observation_id=?", record)
        case 17: if let photo { try assessLifeDexEvidence([.init(kind: .photo, recordID: photo)], disposition: .excludedTest, reason: "Isolated") }
        case 18: if let record { try assessLifeDexEvidence([.init(kind: .observation, recordID: record)], disposition: .needsReview, reason: "Isolated") }
        case 19: try write("UPDATE persons SET display_name=display_name||'.' WHERE id=?", people[0])
        case 20: try write("UPDATE taxa SET rank=CASE rank WHEN 'species' THEN 'subspecies' ELSE 'species' END WHERE id=?", taxon)
        // Written and taken back.
        case 21: try? db.transaction { try db.execute("UPDATE photos SET rating=1 WHERE id=?", [.optional(photo)]); throw LifeDexError.stalePreview }
        // The mark alone, without the photo's own row.
        case 22: if let photo { try write(isMarkedNonBird(photo, database: db) ? "DELETE FROM photo_non_birds WHERE photo_id=?" : "INSERT INTO photo_non_birds(photo_id,marked_at) VALUES (?,'2026-01-01T00:00:00.000Z')", photo) }
        // Originals named in the desk: one more, taken back, its time put right, and one no longer there.
        case 23, 24:
            let id = UUID().uuidString, now = "2026-01-01T00:00:00.000Z", device = UUID().uuidString, person = people.randomElement(using: &dice)!
            try db.transaction {
                try db.execute("INSERT INTO originals(id,created_at,updated_at,origin_device_id,person_id,stem,captured_local) VALUES (?,?,?,?,?,?,?)", [.text(id), .text(now), .text(now), .text(device), .text(person.uuidString), .text("DSC_" + id.prefix(6)), .text(day + "T0\(Int.random(in: 1...9, using: &dice)):10:00")])
                try db.execute("INSERT INTO original_identifications(id,created_at,updated_at,origin_device_id,original_id,kind,taxon_id,batch_id) VALUES (?,?,?,?,?,'species',?,?)", [.text(UUID().uuidString), .text(now), .text(now), .text(device), .text(id), .text(taxon.uuidString), .text(UUID().uuidString)])
            }
        case 25: try write("UPDATE original_identifications SET deleted_at=CASE WHEN deleted_at IS NULL THEN '2026-01-01T00:00:00.000Z' END WHERE id=?", one("SELECT id FROM original_identifications"))
        case 26: try write("UPDATE originals SET captured_local='\(day)T05:00:00' WHERE id=?", one("SELECT id FROM originals"))
        case 27: try write("UPDATE originals SET deleted_at=CASE WHEN deleted_at IS NULL THEN '2026-01-01T00:00:00.000Z' END WHERE id=?", one("SELECT id FROM originals"))
        default: _ = try autoAdmitLifeDex(personIDs: people)
        }
    }
}
