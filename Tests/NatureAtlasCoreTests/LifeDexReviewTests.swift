import Foundation
import XCTest
@testable import NatureAtlasCore

final class LifeDexReviewTests: XCTestCase, @unchecked Sendable {
    func testReviewContextReadsOwnersWithoutApprovingOrInitializing() async throws {
        let f = try await LifeDexReviewFixture(); defer { f.temp.remove() }
        let o = try await f.observe()
        let records = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.selection.recordID, o.id); XCTAssertEqual(record.owners.map(\.id), [f.people[0].id])
        XCTAssertTrue(record.canConfirmProvenance); XCTAssertNil(record.assessment)
        XCTAssertEqual(record.issues.map(\.reason), ["provenance_unreviewed"])
        let db = try f.db(); defer { try? db.close() }
        for table in ["lifedex_evidence_assessments", "lifedex_profiles", "lifedex_entries"] { XCTAssertTrue(try db.query("SELECT * FROM " + table).isEmpty) }
    }

    func testStaleVisualReviewRollsBackWholeBatch() async throws {
        let f = try await LifeDexReviewFixture(); defer { f.temp.remove() }
        _ = try await f.observe(); let changed = try await f.observe()
        let records = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))
        let db = try f.db(); defer { try? db.close() }
        try db.execute("UPDATE observations SET observed_on='2021-01-01' WHERE id=?", [.text(changed.id.uuidString)])
        do {
            _ = try await f.store.assessLifeDexEvidence(records.map(\.selection), disposition: .verified, reason: "Explicit isolated review", expectedFingerprints: Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.sourceFingerprint) }))
            XCTFail("Expected stale review")
        } catch LifeDexError.stalePreview { }
        XCTAssertTrue(try db.query("SELECT * FROM lifedex_evidence_assessments").isEmpty)
        XCTAssertTrue(try db.query("SELECT * FROM lifedex_events").isEmpty)
    }

    func testObserverCorrectionKeepsOriginalRecordAndNumberHistory() async throws {
        let f = try await LifeDexReviewFixture(); defer { f.temp.remove() }
        let original = try await f.observe()
        var record = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))[0]
        _ = try await f.store.assessLifeDexEvidence([record.selection], disposition: .verified, reason: "Isolated initial proof")
        let initial = try await f.store.previewPersonalLifeDex(personIDs: f.people.map(\.id))
        _ = try await f.store.applyPersonalLifeDex(previewID: initial.id)
        try await f.store.correctLifeDexOwnership(record.selection, personIDs: [f.people[1].id], expectedFingerprint: record.sourceFingerprint, reason: "Explicit owner correction")
        let observations = try await f.store.observations(); XCTAssertEqual(observations, [original])
        let first = try await f.store.personalLifeDex(personID: f.people[0].id)
        XCTAssertEqual(first.entries[0].permanentNumber, 1); XCTAssertFalse(first.entries[0].state.observed)
        let second = try await f.store.personalLifeDex(personID: f.people[1].id); XCTAssertEqual(second.total, 0)
        record = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))[0]
        XCTAssertEqual(record.owners.map(\.id), [f.people[1].id]); XCTAssertTrue(record.issues.contains { $0.reason == "evidence_changed_since_review" })
        _ = try await f.store.assessLifeDexEvidence([record.selection], disposition: .verified, reason: "Rechecked new owner", expectedFingerprints: [record.id: record.sourceFingerprint])
        let next = try await f.store.previewPersonalLifeDex(personIDs: f.people.map(\.id)); _ = try await f.store.applyPersonalLifeDex(previewID: next.id)
        let approved = try await f.store.personalLifeDex(personID: f.people[1].id)
        XCTAssertEqual(approved.entries[0].permanentNumber, 1)
        let db = try f.db(); defer { try? db.close() }
        XCTAssertEqual(try db.query("SELECT * FROM observation_observers WHERE observation_id=?", [.text(original.id.uuidString)]).count, 2)
        XCTAssertEqual(try db.query("SELECT * FROM lifedex_events WHERE json_extract(payload_json,'$.operation')='ownershipCorrection'").count, 1)
    }

    func testOwnershipCorrectionRejectsStaleTokensAndUnknownPeople() async throws {
        let f = try await LifeDexReviewFixture(); defer { f.temp.remove() }
        _ = try await f.observe(); let record = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))[0]
        do { try await f.store.correctLifeDexOwnership(record.selection, personIDs: [UUID()], expectedFingerprint: record.sourceFingerprint, reason: "Isolated invalid selection"); XCTFail() } catch LifeDexError.invalidScope { }
        try await f.store.correctLifeDexOwnership(record.selection, personIDs: [f.people[1].id], expectedFingerprint: record.sourceFingerprint, reason: "Explicit owner")
        do { try await f.store.correctLifeDexOwnership(record.selection, personIDs: [f.people[0].id], expectedFingerprint: record.sourceFingerprint, reason: "Stale correction"); XCTFail() } catch LifeDexError.stalePreview { }
        let latest = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))[0]
        XCTAssertEqual(latest.owners.map(\.id), [f.people[1].id])
    }

    func testDatesAndDemoIdentityAreVisibleBeforeProvenanceApproval() async throws {
        let f = try await LifeDexReviewFixture(); defer { f.temp.remove() }
        let account = try await f.store.createSourceAccount(SourceAccountFields(personID: f.people[0].id, source: .ebird, username: "isolated"))
        let checklist = try await f.store.createChecklist(ChecklistFields(sourceAccountID: account.id, submissionID: "S_ISOLATED", observedOn: "2019-01-01"))
        var o = ObservationFields(observedOn: "2020-01-01"); o.source = .ebird; o.sourceAccountID = account.id; o.sourceRecordID = "S_ISOLATED"; o.sourceItemKey = "one"; o.checklistID = checklist.id; o.taxonID = f.taxon.id; o.identificationStatus = .confirmed
        _ = try await f.store.createObservation(o, observerIDs: [f.people[0].id])
        let record = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))[0]
        XCTAssertFalse(record.canConfirmProvenance)
        XCTAssertTrue(Set(record.issues.map(\.reason)).isSuperset(of: ["provenance_unreviewed", "date_conflict"]))
        var demo = TaxonFields(scientificName: "Demo species"); demo.status = .accepted; demo.classificationSource = "TEST · UI fixture"
        let saved = try await f.store.createTaxon(demo); o = ObservationFields(observedOn: "2020-01-01"); o.taxonID = saved.id; o.identificationStatus = .confirmed
        let test = try await f.store.createObservation(o, observerIDs: [f.people[0].id])
        let all = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))
        XCTAssertFalse(try XCTUnwrap(all.first { $0.selection.recordID == test.id }).canConfirmProvenance)
    }

    func testPhotoOwnershipCorrectionPreservesBytesLinksAndRequiresFreshApproval() async throws {
        let f = try await LifeDexReviewFixture(); defer { f.temp.remove() }
        let source = f.temp.url.appendingPathComponent("Source/photo.jpg")
        try JPEGFixture.write(source, date: "2020:01:02 03:04:05")
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(source)); draft.photographerID = f.people[0].id
        _ = try await f.store.importJPEGs([draft])
        let importedPhotos = try await f.store.readyPhotos()
        let photo = try XCTUnwrap(importedPhotos.first)
        _ = try await f.store.associatePhotoWithTaxon(PhotoTaxonFields(photoID: photo.id, taxonID: f.taxon.id, status: .confirmed))
        var records = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))
        var record = try XCTUnwrap(records.first)
        _ = try await f.store.assessLifeDexEvidence([record.selection], disposition: .verified, reason: "Isolated photographic evidence")
        let initial = try await f.store.previewPersonalLifeDex(personIDs: f.people.map(\.id))
        _ = try await f.store.applyPersonalLifeDex(previewID: initial.id)
        try await f.store.correctLifeDexOwnership(record.selection, personIDs: [f.people[1].id], expectedFingerprint: record.sourceFingerprint, reason: "Isolated photographer correction")
        let corrected = try await f.store.photoDetail(id: photo.id).photo
        var expected = photo.fields; expected.photographerPersonID = f.people[1].id
        // Association also confirms the photograph's identification; ownership changes only its person.
        expected.identificationStatus = corrected.fields.identificationStatus
        XCTAssertEqual(corrected.fields, expected)
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: f.temp.url.appendingPathComponent(photo.fields.relativePath)))
        records = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))
        record = try XCTUnwrap(records.first)
        XCTAssertTrue(record.issues.contains { $0.reason == "evidence_changed_since_review" })
        _ = try await f.store.assessLifeDexEvidence([record.selection], disposition: .verified, reason: "Explicit new photographer proof", expectedFingerprints: [record.id: record.sourceFingerprint])
        let preview = try await f.store.previewPersonalLifeDex(personIDs: f.people.map(\.id)); _ = try await f.store.applyPersonalLifeDex(previewID: preview.id)
        let second = try await f.store.personalLifeDex(personID: f.people[1].id)
        XCTAssertEqual(second.entries.first?.formattedNumber, "No. 0001"); XCTAssertTrue(second.entries[0].state.photographed); XCTAssertFalse(second.entries[0].state.observed)
        let db = try f.db(); defer { try? db.close() }
        XCTAssertEqual(try db.query("SELECT * FROM photo_taxa").count, 1)
        XCTAssertTrue(try db.query("SELECT * FROM observations").isEmpty); XCTAssertTrue(try db.query("SELECT * FROM checklists").isEmpty)
    }

    func testConceptFreezeIsVisibleToReviewAndCannotBeApprovedAway() async throws {
        let f = try await LifeDexReviewFixture(); defer { f.temp.remove() }
        _ = try await f.observe()
        var target = f.taxon.fields; target.scientificName = "Alcedo isolated"
        let other = try await f.store.createTaxon(target)
        target.scientificName = "Alcedo merged"
        let merged = try await f.store.createTaxon(target)
        _ = try await f.store.recordLifeDexConceptChange(kind: .merge, from: [f.taxon.id, other.id], to: [merged.id], reason: "Isolated concept freeze")
        let records = try await f.store.lifeDexReviewRecords(personIDs: f.people.map(\.id))
        let record = try XCTUnwrap(records.first)
        XCTAssertFalse(record.canConfirmProvenance); XCTAssertTrue(record.issues.contains { $0.reason == "concept_change" })
        let preview = try await f.store.previewPersonalLifeDex(personIDs: f.people.map(\.id)); XCTAssertEqual(preview.newEntryCount, 0)
    }
}

private struct LifeDexReviewFixture {
    let temp: TemporaryDirectory
    let store: LibraryStore
    let people: [Person]
    let taxon: Taxon
    init() async throws {
        temp = try TemporaryDirectory(); store = try await LibraryStore.openWithFamily(root: temp.url)
        people = try await store.snapshot().people
        var fields = TaxonFields(scientificName: "Alcedo atthis"); fields.status = .accepted; fields.lineage.className = "Aves"
        taxon = try await store.createTaxon(fields)
    }
    func db() throws -> SQLiteConnection { try SQLiteConnection(url: temp.url.appendingPathComponent("atlas.sqlite")) }
    func observe() async throws -> Observation {
        var o = ObservationFields(observedOn: "2020-01-01"); o.taxonID = taxon.id; o.identificationStatus = .confirmed
        return try await store.createObservation(o, observerIDs: [people[0].id])
    }
}
