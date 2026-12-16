import Foundation
import XCTest
@testable import NatureAtlasCore

final class ArchiveReviewTests: XCTestCase, @unchecked Sendable {
    func testUnionUsesInternalSpeciesAndActualObserversWithSeparateCountSemantics() async throws {
        try await withEditingFixture { f in
            let a = f.h.fields.photographerPersonID!, b = f.w.fields.photographerPersonID!
            var fields = ObservationFields(observedOn: "2025-12-31")
            fields.taxonID = f.a.id; fields.identificationStatus = .confirmed; fields.count = .exact(3)
            _ = try await f.store.createObservation(fields, observerIDs: [a, b])
            fields.observedOn = "2026-01-01"; fields.count = .exact(0)
            _ = try await f.store.createObservation(fields, observerIDs: [a])
            fields.taxonID = nil; fields.identificationStatus = .candidate; fields.count = .notRecorded
            _ = try await f.store.createObservation(fields, observerIDs: [a])
            let report = try await f.store.statistics()
            XCTAssertEqual(report.summary.observationRecords, 4); XCTAssertEqual(report.summary.observedSpecies, 2)
            XCTAssertEqual(report.summary.unknownCountRecords, 1); XCTAssertEqual(report.summary.knownCountSubtotal, 3)
            XCTAssertEqual(report.summary.exactCountRecords, 2); XCTAssertEqual(report.summary.unrecordedCountRecords, 1)
            XCTAssertEqual(report.summary.registeredEvents, 0); XCTAssertEqual(report.summary.ungroupedObservationRecords, 4)
            XCTAssertEqual(report.summary.personalPhotos, 2); XCTAssertEqual(report.summary.unresolvedObservationRecords, 1)
            let individual = try await f.store.statistics(StatisticsFilter(personID: a, year: 2026))
            XCTAssertEqual(individual.summary.observationRecords, 2); XCTAssertEqual(individual.summary.observedSpecies, 0)
            XCTAssertEqual(individual.people.first { $0.person.id == b }?.summary.observedSpecies, 1)
        }
    }

    func testYearLifeListKeepsAllTimeFirstDateAndDoesNotRecountOldSpeciesAsNew() async throws {
        try await withEditingFixture { f in
            var fields = f.observation.fields; fields.observedOn = "2024-05-01"
            _ = try await f.store.createObservation(fields, observerIDs: [f.w.fields.photographerPersonID!])
            let filter = StatisticsFilter(year: 2026)
            let report = try await f.store.statistics(filter), life = try await f.store.lifeList(filter, limit: 1)
            XCTAssertTrue(report.annualNewSpecies.isEmpty); XCTAssertEqual(report.availableYears, [2026, 2024])
            XCTAssertEqual(life.entries.first?.firstObservedOn, "2024-05-01")
            XCTAssertEqual(life.entries.first?.lastObservedOn, "2026-01-02"); XCTAssertEqual(life.entries.first?.periodObservationCount, 1)
        }
    }

    func testGenusAndZeroCountsDoNotCountAsObservedSpeciesAndOverflowIsExplicit() async throws {
        try await withEditingFixture { f in
            var genus = TaxonFields(scientificName: "TEST FIXTURE genus"); genus.rank = .genus
            let taxon = try await f.store.createTaxon(genus)
            var fields = ObservationFields(observedOn: "2026-01-03"); fields.taxonID = taxon.id; fields.identificationStatus = .confirmed
            fields.count = .exact(Int64.max)
            _ = try await f.store.createObservation(fields, observerIDs: [f.h.fields.photographerPersonID!])
            fields.taxonID = f.a.id; fields.count = .exact(1)
            _ = try await f.store.createObservation(fields, observerIDs: [f.h.fields.photographerPersonID!])
            let report = try await f.store.statistics()
            XCTAssertNil(report.summary.knownCountSubtotal); XCTAssertEqual(report.summary.observedSpecies, 2)
            XCTAssertEqual(report.summary.unresolvedObservationRecords, 1)
        }
    }

    func testPhotographedSpeciesRequiresConfirmedPersonalWorkAndActualPhotographer() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .candidate)]; try await f.apply(edit, to: [f.h])
            edit.taxa = [.identify(f.b.id, .confirmed)]; try await f.apply(edit, to: [f.reference])
            assertCSVEqual(try await f.store.statistics().summary.photographedSpecies, 0)
            edit.taxa = [.identify(f.a.id, .confirmed)]; edit.featured = .set(true); try await f.apply(edit, to: [f.h])
            let all = try await f.store.statistics(), b = try await f.store.statistics(StatisticsFilter(personID: f.w.fields.photographerPersonID))
            XCTAssertEqual(all.summary.photographedSpecies, 1); XCTAssertEqual(all.summary.featuredPhotos, 1)
            XCTAssertEqual(b.summary.photographedSpecies, 0)
            let dated = try await f.store.statistics(StatisticsFilter(year: 2026))
            XCTAssertEqual(dated.summary.personalPhotos, 1); XCTAssertEqual(dated.summary.undatedPersonalPhotos, 1)
        }
    }

    func testRegisteredEventsDoNotInferAnEventFromSharedDates() async throws {
        try await withEditingFixture { f in
            let a = f.h.fields.photographerPersonID!, b = f.w.fields.photographerPersonID!
            let session = try await f.store.createFieldSession(FieldSessionFields(activityDate: "2026-01-02"), participantIDs: [a])
            var fields = f.observation.fields; fields.sessionID = session.id
            _ = try await f.store.createObservation(fields, observerIDs: [b])
            let all = try await f.store.statistics(), individual = try await f.store.statistics(StatisticsFilter(personID: b))
            XCTAssertEqual(all.summary.registeredEvents, 1); XCTAssertEqual(all.summary.observationRecords, 2)
            XCTAssertEqual(all.summary.ungroupedObservationRecords, 1); XCTAssertEqual(individual.summary.registeredEvents, 1)
        }
    }

    func testInboxEveryCategoryAndScopeExcludesExternalByDefault() async throws {
        try await withEditingFixture { f in
            let counts = try await f.store.inboxCounts()
            XCTAssertEqual(counts.count, InboxCategory.allCases.count)
            for count in counts { assertCSVEqual(try await f.store.inbox(count.category, limit: 1).total, count.count) }
            assertCSVEqual(try await f.store.inbox(.unassociatedPhotos).total, 2)
            assertCSVEqual(try await f.store.inbox(.missingDates).total, 1)
            assertCSVEqual(try await f.store.inbox(.missingDevices).total, 2)
            assertCSVEqual(try await f.store.inbox(.unassociatedPhotos, filter: InboxFilter(includeExternalReferences: true)).total, 3)
            assertCSVEqual(try await f.store.inbox(.unassociatedPhotos, filter: InboxFilter(personID: f.w.fields.photographerPersonID, includeExternalReferences: true)).total, 1)
            let page = try await f.store.inbox(.unassociatedPhotos, limit: 1, offset: 1)
            XCTAssertEqual(page.entries.count, 1); XCTAssertNotNil(page.entries[0].photoID)
        }
    }

    func testCandidateQueriesAreReadOnlyAndManualAssociationResolvesInbox() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .candidate)]; try await f.apply(edit, to: [f.h])
            let before = try await f.store.photoDetail(id: f.h.id)
            let suggestions = try await f.store.observationCandidates(photoID: f.h.id)
            XCTAssertEqual(suggestions.map(\.entry.id), [f.observation.id]); XCTAssertEqual(suggestions[0].reasons.count, 1)
            assertCSVEqual(try await f.store.inbox(.observationCandidates).total, 1)
            assertCSVEqual(try await f.store.inbox(.candidatePhotos).total, 1)
            assertCSVEqual(try await f.store.photoDetail(id: f.h.id), before)
            assertCSVEqual(try await f.store.observationCandidates(photoID: f.reference.id).count, 0)
            edit = PhotoEdit(); edit.addObservations = [f.observation.id]; try await f.apply(edit, to: [f.h])
            assertCSVEqual(try await f.store.inbox(.observationCandidates).total, 0)
            assertCSVEqual(try await f.store.observationCandidates(photoID: f.h.id).count, 0)
            assertCSVEqual(try await f.store.observations(), [f.observation])
        }
    }

    func testCSVMappingConflictAndFailedImportNavigateToTheirOwnTargets() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.row(name: "TEST FIXTURE alpha")
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row]))))
        row["Count"] = "5"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row]))))
        let changedFile = try ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "TEST FIXTURE beta", id: "S_TEST_2")]))
        let changed = try await f.plan(changedFile)
        do { _ = try await f.store.runObservationImport(changed, failAfter: 1); XCTFail("Expected injected failure") } catch { }
        let conflicts = try await f.store.inbox(.sourceConflicts), issues = try await f.store.inbox(.importIssues)
        XCTAssertEqual(conflicts.total, 1); XCTAssertNotNil(conflicts.entries[0].observationImportBatchID)
        XCTAssertEqual(issues.total, 1); XCTAssertNotNil(issues.entries[0].observationImportBatchID)
        assertCSVEqual(try await f.store.inbox(.pendingMappings, filter: InboxFilter(personID: f.helen)).total, 1)
        assertCSVEqual(try await f.store.inbox(.pendingMappings, filter: InboxFilter(personID: f.wendy)).total, 0)
        let mapping = try await f.store.taxonMappings()[0]
        assertCSVEqual(try await f.store.taxonMapping(id: mapping.id), mapping)
        try await f.store.confirmTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, newTaxon: TaxonFields(scientificName: "TEST FIXTURE alpha"))
        assertCSVEqual(try await f.store.inbox(.pendingMappings).total, 0)
        assertCSVEqual(try await f.store.inbox(.unconfirmedObservations).total, 0)
        try await f.store.close()
    }

    func testLocationMapRetainsSourcePrivacyAndLiteralSearchAndExactJournalNavigation() async throws {
        try await withEditingFixture { f in
            var location = LocationFields(name: "TEST FIXTURE 100% _ 地点")
            location.latitude = 35; location.longitude = 139; location.coordinatePrecision = .obscured
            let located = try await f.store.createLocation(location)
            location.name = "TEST FIXTURE withheld"; location.latitude = nil; location.longitude = nil; location.coordinatePrecision = .withheld
            let hidden = try await f.store.createLocation(location)
            for id in [located.id, hidden.id] {
                var fields = f.observation.fields; fields.locationID = id
                _ = try await f.store.createObservation(fields, observerIDs: [f.h.fields.photographerPersonID!])
            }
            let map = try await f.store.locationMap()
            XCTAssertEqual(map.total, 2); XCTAssertEqual(map.locatedCount, 1); XCTAssertEqual(map.observationsWithoutLocation, 1)
            XCTAssertFalse(map.entries.first { $0.id == hidden.id }!.hasDisplayableCoordinates)
            XCTAssertEqual(map.entries.first { $0.id == located.id }?.location.fields.coordinatePrecision, .obscured)
            assertCSVEqual(try await f.store.locationMap(search: "% _").total, 1)
            assertCSVEqual(try await f.store.locationMap(personID: f.w.fields.photographerPersonID).total, 0)
            var filter = ObservationJournalFilter(); filter.locationID = located.id
            let page = try await f.store.observationJournal(filter)
            XCTAssertEqual(page.total, 1); filter.observationID = f.observation.id
            assertCSVEqual(try await f.store.observationJournal(filter).total, 0)
            filter.locationID = nil; assertCSVEqual(try await f.store.observationJournal(filter).entries[0].id, f.observation.id)
        }
    }

    func testInvalidReviewPaginationAndYearAreRejected() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        do { _ = try await store.statistics(StatisticsFilter(year: 0)); XCTFail() } catch { }
        do { _ = try await store.lifeList(limit: 501); XCTFail() } catch { }
        do { _ = try await store.inbox(.missingDates, offset: -1); XCTFail() } catch { }
        do { _ = try await store.locationMap(limit: 0); XCTFail() } catch { }
        try await store.close()
    }

    func testV6MigrationPreservesExistingRecordsAndRollsBackIndexFailure() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let layout = LibraryLayout(root: temp.url); let manifest = try layout.prepare()
        let db = try SQLiteConnection(url: layout.database); defer { try? db.close() }
        try SchemaMigrator.migrate(db, through: 5); try ConfigurationRepository.seedFamily(db, manifest: manifest)
        let before = try ArchiveRepository.insert(TaxonFields(scientificName: "TEST FIXTURE migration"), into: db, origin: manifest.originDeviceID)
        try db.execute("CREATE INDEX photos_year_person_idx ON photos(id)")
        XCTAssertThrowsError(try SchemaMigrator.migrate(db))
        XCTAssertEqual(try db.query("PRAGMA user_version")[0].integer("user_version"), 5)
        XCTAssertTrue(try db.query("SELECT name FROM sqlite_master WHERE name='observations_year_idx'").isEmpty)
        try db.execute("DROP INDEX photos_year_person_idx"); try SchemaMigrator.migrate(db)
        XCTAssertEqual(try ArchiveRepository.record(TaxonFields.self, id: before.id, in: db), before)
    }
}
