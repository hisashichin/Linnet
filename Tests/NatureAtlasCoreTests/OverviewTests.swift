import XCTest
@testable import NatureAtlasCore

final class OverviewTests: XCTestCase, @unchecked Sendable {
    func testGroupsUseReliableClassificationAndCountryIdentifiers() async throws {
        try await withEditingFixture { f in
            let person = f.h.fields.photographerPersonID!
            var bird = TaxonFields(scientificName: "TEST bird"); bird.lineage.className = "Aves"
            let taxon = try await f.store.createTaxon(bird)
            for code in ["JP", "jp", "TW"] {
                var o = ObservationFields(observedOn: "2026-01-01"); o.taxonID = taxon.id; o.identificationStatus = .confirmed
                o.rawPayload = "{\"country_code\":\"\(code)\"}"
                _ = try await f.store.createObservation(o, observerIDs: [person, f.w.fields.photographerPersonID!])
            }
            var unknown = ObservationFields(observedOn: "2026-01-01")
            unknown.originalCommonName = "Bird"; unknown.rawPayload = "{\"country\":\"Japan\",\"State/Province\":\"Tokyo\"}"
            _ = try await f.store.createObservation(unknown, observerIDs: [person])
            var zero = unknown; zero.count = .exact(0); zero.taxonID = taxon.id
            zero.identificationStatus = .confirmed; zero.rawPayload = "{\"country_code\":\"US\"}"
            _ = try await f.store.createObservation(zero, observerIDs: [person])
            let r = try await f.store.statistics(StatisticsFilter(personID: person))
            XCTAssertEqual(r.observedGroups.map(\.group), [.birds])
            XCTAssertEqual(r.observedGroups.first?.recordCount, 3)
            XCTAssertEqual(r.unclassifiedGroupRecords, 1)
            XCTAssertEqual(Set(r.regions.map(\.code)), ["JP", "TW"])
            XCTAssertEqual(r.regions.first { $0.code == "JP" }?.observationCount, 2)
            XCTAssertEqual(r.unassignedRegionRecords, 1)
            XCTAssertEqual(r.summary.observedSpecies, 1)
            let map = try await f.store.locationMap(personID: person)
            XCTAssertEqual(Set(map.overview!.regions.map(\.code)), Set(r.regions.map(\.code)))
        }
    }

    func testChecklistAndRecentActivityDeduplicateOnlyExplicitIdentities() async throws {
        try await withEditingFixture { f in
            let a = f.h.fields.photographerPersonID!, b = f.w.fields.photographerPersonID!
            var listIDs = Set<UUID>()
            for person in [a, b] {
                let account = try await f.store.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: person.uuidString))
                let list = try await f.store.createChecklist(ChecklistFields(sourceAccountID: account.id, submissionID: "S_SHARED", observedOn: "2026-01-01"))
                listIDs.insert(list.id)
                for index in 0..<3 {
                    var o = ObservationFields(observedOn: "2026-01-01")
                    o.source = .ebird; o.sourceAccountID = account.id; o.sourceRecordID = "S_SHARED"; o.sourceItemKey = String(index)
                    o.checklistID = list.id; o.taxonID = f.a.id; o.identificationStatus = .confirmed
                    o.originalCommonName = "TEST bird \(index)"; o.rawPayload = "{\"State/Province\":\"JP-13\"}"
                    _ = try await f.store.createObservation(o, observerIDs: [person])
                }
            }
            let report = try await f.store.statistics()
            XCTAssertEqual(report.summary.checklistRecords, 1)
            XCTAssertEqual(report.summary.observationRecords, 7)
            for person in [a, b] {
                let personal = try await f.store.statistics(StatisticsFilter(personID: person))
                XCTAssertEqual(personal.summary.checklistRecords, 1)
                XCTAssertEqual(personal.observedGroups.first?.recordCount, 3)
            }
            let activities = try await f.store.overviewActivities(limit: 20)
            let shared = try XCTUnwrap(activities.first { $0.id == "ebird:S_SHARED" })
            XCTAssertEqual(shared.recordCount, 6); XCTAssertEqual(shared.speciesCount, 1)
            XCTAssertEqual(shared.observerNames.count, 2)
            let equivalents = try await f.store.equivalentChecklistIDs(shared.checklistID!)
            XCTAssertEqual(equivalents, listIDs)
            var filter = ObservationJournalFilter(); filter.checklistID = shared.checklistID
            let detail = try await f.store.observationJournal(filter)
            XCTAssertEqual(detail.total, shared.recordCount)
            filter.personID = a
            let personalDetail = try await f.store.observationJournal(filter)
            XCTAssertEqual(personalDetail.total, 3)
            for _ in 0..<2 {
                var independent = ObservationFields(observedOn: "2026-01-01")
                independent.originalCommonName = "same day and location is not a checklist"
                _ = try await f.store.createObservation(independent, observerIDs: [a])
            }
            let inatAccount = try await f.store.createSourceAccount(SourceAccountFields(personID: a, source: .inaturalist, username: "TEST inat"))
            var inat = ObservationFields(observedOn: "2026-01-01")
            inat.source = .inaturalist; inat.sourceAccountID = inatAccount.id; inat.sourceRecordID = "42"
            inat.rawPayload = "{\"iconic_taxon_name\":\"Mammalia\"}"
            _ = try await f.store.createObservation(inat, observerIDs: [a])
            let after = try await f.store.statistics()
            XCTAssertEqual(after.summary.checklistRecords, 1)
            XCTAssertEqual(Set(after.observedGroups.map(\.group)), [.birds, .mammals])
            let rows = try await f.store.overviewActivities(limit: 20)
            XCTAssertEqual(rows.count, activities.count + 3)
        }
    }

    func testRecentChecklistsStayIndependentWithinSameSessionAndUseChecklistTime() async throws {
        try await withEditingFixture { f in
            let person = f.h.fields.photographerPersonID!
            let account = try await f.store.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: "TEST chronological"))
            let location = try await f.store.createLocation(LocationFields(name: "TEST same place"))
            var sessionFields = FieldSessionFields(activityDate: "2099-01-02")
            sessionFields.locationID = location.id; sessionFields.startTime = "07:00"
            let session = try await f.store.createFieldSession(sessionFields, participantIDs: [person])
            for (identity, time, observationTime) in [("S_Z_EARLY", "08:00", "20:00"), ("S_A_LATE", "18:00", "06:00")] {
                var fields = ChecklistFields(sourceAccountID: account.id, submissionID: identity, observedOn: "2099-01-02")
                fields.observedTime = time; fields.sessionID = session.id; fields.locationID = location.id
                let checklist = try await f.store.createChecklist(fields)
                for index in 0..<2 {
                    var o = ObservationFields(observedOn: "2099-01-02")
                    o.observedTime = observationTime; o.source = .ebird; o.sourceAccountID = account.id
                    o.sourceRecordID = identity; o.sourceItemKey = String(index); o.checklistID = checklist.id
                    o.sessionID = session.id; o.locationID = location.id; o.taxonID = f.a.id; o.identificationStatus = .confirmed
                    _ = try await f.store.createObservation(o, observerIDs: [person])
                }
            }
            let rows = try await f.store.overviewActivities(personID: person)
            XCTAssertEqual(Array(rows.prefix(2)).map(\.id), ["ebird:S_A_LATE", "ebird:S_Z_EARLY"])
            XCTAssertEqual(Array(rows.prefix(2)).map(\.observedTime), ["18:00", "08:00"])
            XCTAssertTrue(rows.prefix(2).allSatisfy { $0.checklistID != nil && $0.sessionID == nil && $0.recordCount == 2 })
            XCTAssertEqual(rows[0].locationNames, rows[1].locationNames)
            let report = try await f.store.statistics(StatisticsFilter(personID: person))
            XCTAssertEqual(report.summary.checklistRecords, 2)
        }
    }

    func testOverviewPrioritizesPersonalFeaturedPhotosAndCountsSpeciesByID() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]
            try await f.apply(edit, to: [f.h, f.w])
            edit.taxa = [.identify(f.b.id, .confirmed)]; edit.featured = .set(true)
            try await f.apply(edit, to: [f.reference])
            edit.taxa = []; try await f.apply(edit, to: [f.h])
            let photos = try await f.store.overviewPhotos()
            XCTAssertEqual(photos.first?.id, f.h.id)
            XCTAssertEqual(Set(photos.map(\.id)), [f.h.id, f.w.id])
            let counts = try await f.store.statistics()
            let species = try await f.store.countedSpecies(StatisticsFilter(), photographed: true)
            XCTAssertEqual(counts.summary.photographedSpecies, 1)
            XCTAssertEqual(species.map(\.id), [f.a.id])
            let person = try await f.store.overviewPhotos(personID: f.w.fields.photographerPersonID)
            XCTAssertEqual(person.map(\.id), [f.w.id])
        }
    }

    func testEmptyExplicitChecklistIsCountedAndNamesDoNotDefineSpeciesIdentity() async throws {
        try await withEditingFixture { f in
            let person = f.h.fields.photographerPersonID!
            let account = try await f.store.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: "TEST empty"))
            _ = try await f.store.createChecklist(ChecklistFields(sourceAccountID: account.id, submissionID: "S_EMPTY", observedOn: "2026-01-01"))
            for _ in 0..<2 {
                let t = try await f.store.createTaxon(TaxonFields(scientificName: "TEST shared name"))
                var o = ObservationFields(observedOn: "2026-01-01")
                o.taxonID = t.id; o.identificationStatus = .confirmed
                _ = try await f.store.createObservation(o, observerIDs: [person])
            }
            var higher = TaxonFields(scientificName: "TEST genus"); higher.rank = .genus
            let genus = try await f.store.createTaxon(higher)
            var o = ObservationFields(observedOn: "2026-01-01"); o.taxonID = genus.id; o.identificationStatus = .confirmed
            _ = try await f.store.createObservation(o, observerIDs: [person])
            let r = try await f.store.statistics(StatisticsFilter(personID: person))
            XCTAssertEqual(r.summary.checklistRecords, 1)
            XCTAssertEqual(r.summary.observedSpecies, 2)
            let counted = try await f.store.countedSpecies(StatisticsFilter(personID: person), photographed: false)
            XCTAssertEqual(counted.count, 2)
        }
    }
}
