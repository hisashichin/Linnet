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
