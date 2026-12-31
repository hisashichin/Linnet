import Foundation
import XCTest
@testable import LinnetCore

final class ObservationImportTests: XCTestCase, @unchecked Sendable {
    func testTwoAccountsKeepIndependentRecordsAndChecklistSpeciesRows() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let file = try ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo atthis"), CSVFixture.row(name: "Vulpes vulpes")]))
        for (account, person) in [(f.helenAccount, f.helen), (f.wendyAccount, f.wendy)] {
            let plan = try await f.store.previewObservationImport(file, accountID: account, observerIDs: [person])
            XCTAssertEqual(plan.newCount, 2)
            let result = try await f.store.importObservations(plan)
            XCTAssertEqual(result.inserted, 2)
        }
        let snapshot = try await f.store.snapshot(), observers = try await f.store.observers(), summary = try await f.store.observationSummary()
        XCTAssertEqual(snapshot.inventory.checklists, 2)
        XCTAssertEqual(snapshot.inventory.observations, 4)
        XCTAssertEqual(snapshot.inventory.fieldSessions, 0)
        XCTAssertEqual(snapshot.inventory.taxa, 0)
        XCTAssertEqual(observers.count, 4)
        XCTAssertEqual(summary.unknownCountRecords, 4)
        XCTAssertEqual(summary.knownCountSubtotal, 0)
        XCTAssertEqual(summary.observedSpeciesCount, 0)
        assertCSVEqual(try await f.store.photoObservations().count, 0)
    }

    func testRepeatedAndReorderedCSVIsIdempotentAcrossReopen() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let rows = [CSVFixture.row(name: "Alcedo atthis"), CSVFixture.row(name: "Vulpes vulpes", id: "S_TEST_2")]
        let file = try ObservationCSVImporter.parse(CSVFixture.data(rows))
        _ = try await f.store.importObservations(f.plan(file))
        let before = try await f.store.observations()
        try await f.store.close()
        let reopened = try LibraryStore(root: f.root, mode: .existing)
        let reordered = try ObservationCSVImporter.parse(CSVFixture.encode(Array(rows.reversed()), headers: Array(CSVFixture.headers.reversed())))
        let plan = try await reopened.previewObservationImport(reordered, accountID: f.helenAccount, observerIDs: [f.helen])
        XCTAssertEqual(plan.duplicateCount, 2)
        assertCSVEqual(try await reopened.importObservations(plan).duplicates, 2)
        assertCSVEqual(try await reopened.observations(), before)
        assertCSVEqual(try await reopened.observationImportBatches().count, 2)
    }

    func testSourceChangesDefaultKeepThenExplicitUpdatePreservesIdentityAndAudit() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.row(name: "Alcedo atthis")
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row]))))
        let original = try await f.store.observations()[0]
        row["Observation Details"] = "[TEST FIXTURE] changed 中文"; row["Count"] = "7"
        let file = try ObservationCSVImporter.parse(CSVFixture.data([row]))
        let keep = try await f.plan(file)
        XCTAssertEqual(keep.changedCount, 1)
        let kept = try await f.store.importObservations(keep)
        XCTAssertEqual(kept.conflicts, 1)
        assertCSVEqual(try await f.store.observations()[0], original)
        let update = try await f.plan(file, policy: .updateSource)
        assertCSVEqual(try await f.store.importObservations(update).updated, 1)
        let after = try await f.store.observations()[0]
        XCTAssertEqual(after.id, original.id)
        XCTAssertEqual(after.metadata.createdAt, original.metadata.createdAt)
        XCTAssertEqual(after.metadata.revision, 2)
        XCTAssertEqual(after.fields.count, .exact(7))
        let db = try SQLiteConnection(url: f.root.appendingPathComponent("atlas.sqlite")); defer { try? db.close() }
        let before = try db.query("SELECT before_fields_json FROM observation_import_items WHERE status='updated'").first!.string("before_fields_json")
        XCTAssertTrue(before.contains("[TEST FIXTURE] notes"))
    }

    func testChangedChecklistRequiresCompleteGroupAndUpdatesSharedMetadataOnce() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var rows = [CSVFixture.row(name: "Alcedo atthis"), CSVFixture.row(name: "Vulpes vulpes")]
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data(rows))))
        for i in rows.indices { rows[i]["Date"] = "2026-10-19" }
        let partial = try await f.plan(ObservationCSVImporter.parse(CSVFixture.data([rows[0]])), policy: .updateSource)
        XCTAssertEqual(partial.conflictCount, 1)
        _ = try await f.store.importObservations(partial)
        let full = try await f.plan(ObservationCSVImporter.parse(CSVFixture.data(rows)), policy: .updateSource)
        XCTAssertEqual(full.changedCount, 2)
        assertCSVEqual(try await f.store.importObservations(full).updated, 2)
        let checklists = try await f.store.checklists(), observations = try await f.store.observations()
        XCTAssertEqual(checklists[0].metadata.revision, 2)
        XCTAssertEqual(checklists[0].fields.observedOn, "2026-10-19")
        XCTAssertTrue(observations.allSatisfy { $0.fields.observedOn == "2026-10-19" })
    }

    func testDuplicateSourceRowsAndInvalidRowsBlockAllBusinessWrites() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let row = CSVFixture.row(name: "Alcedo atthis")
        for rows in [[row, row], [row, row.merging(["Submission ID": "S_TEST_2", "Date": "2026-02-30"]) { _, new in new }]] {
            let plan = try await f.plan(ObservationCSVImporter.parse(CSVFixture.data(rows)))
            XCTAssertFalse(plan.canImport)
            do { _ = try await f.store.importObservations(plan); XCTFail("Must not import invalid preview") } catch { }
        }
        assertCSVEqual(try await f.store.snapshot().inventory.observations, 0)
        assertCSVEqual(try await f.store.locations().count, 0)
    }

    func testObserverMismatchDoesNotReassignExistingRecordsAndPreviewCanBecomeStale() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let file = try ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo atthis")]))
        let stale = try await f.plan(file)
        _ = try await f.store.importObservations(stale)
        do { _ = try await f.store.importObservations(stale); XCTFail("Must re-preview") } catch ObservationImportError.stalePreview { }
        let mismatch = try await f.store.previewObservationImport(file, accountID: f.helenAccount, observerIDs: [f.wendy], policy: .updateSource)
        XCTAssertEqual(mismatch.conflictCount, 1)
        _ = try await f.store.importObservations(mismatch)
        assertCSVEqual(try await f.store.observers()[0].fields.personID, f.helen)
    }

    func testCancellationAndInjectedFailureRollBackWholeFileButKeepAudit() async throws {
        for cancel in [true, false] {
            let f = try await CSVImportFixture(); defer { f.temp.remove() }
            let file = try ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo atthis"), CSVFixture.row(name: "Vulpes vulpes", id: "S_TEST_2")]))
            let plan = try await f.plan(file)
            if cancel {
                let task = Task { try await f.store.importObservations(plan) { progress in if progress.completed == 1 { withUnsafeCurrentTask { $0?.cancel() } } } }
                let result = try await task.value; XCTAssertTrue(result.cancelled)
            } else {
                do { _ = try await f.store.runObservationImport(plan, failAfter: 1); XCTFail("Expected rollback") } catch { }
            }
            let snapshot = try await f.store.snapshot(), batches = try await f.store.observationImportBatches()
            XCTAssertEqual(snapshot.inventory.observations, 0); XCTAssertEqual(snapshot.inventory.checklists, 0)
            XCTAssertEqual(snapshot.inventory.locations, 0); assertCSVEqual(try await f.store.taxonMappings().count, 0)
            XCTAssertEqual(batches.count, 1); XCTAssertEqual(batches[0].status, cancel ? "cancelled" : "failed"); XCTAssertFalse(batches[0].withdrew)
            XCTAssertEqual(batches[0].message == nil, cancel, "one that was given up went wrong in nothing")
            let log = try await f.store.observationImportLog(batchID: batches[0].id)
            assertCSVEqual(log.count, 2)
            // Each line reads back what it said, so the import can be shown by bird, day and place.
            XCTAssertEqual(log.first?.scientificName, "Alcedo atthis"); XCTAssertEqual(log.first?.commonName, "[TEST FIXTURE] 名前")
            XCTAssertEqual(log.first?.observedOn, "2026-10-18"); XCTAssertEqual(log.first?.location, "[TEST FIXTURE] 地点"); XCTAssertEqual(log.first?.count, "X")
        }
    }

    /// What stopped an import is kept in words one can act on, never the library's own.
    func testAFailureIsToldInPlainWords() {
        func told(_ code: Int32) -> String { LibraryStore.importFailure(SQLiteFailure(code: code, message: "database or disk is full")).localizedDescription }
        XCTAssertEqual(told(13), "磁盘空间不足，请腾出空间后重新导入。"); XCTAssertEqual(told(8), told(10)); XCTAssertEqual(told(778), told(10), "an extended code"); XCTAssertEqual(told(1), "写入资料库时出错，请重新导入。")
        XCTAssertEqual(LibraryStore.importFailure(ObservationImportError.sourceChanged), .sourceChanged)
    }

    /// Lines left as they were, and an import that broke off, wait only until the same account's next import goes through.
    func testALaterImportOfTheAccountSettlesWhatWasLeft() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        func file(_ count: String) throws -> ObservationImportFile {
            var rows = [CSVFixture.row(name: "Alcedo atthis"), CSVFixture.row(name: "Vulpes vulpes")]; rows[0]["Count"] = count; rows[1]["Count"] = count
            return try ObservationCSVImporter.parse(CSVFixture.data(rows))
        }
        func waiting() async throws -> [Int] { try await [f.store.inbox(.sourceConflicts).total, f.store.inbox(.importIssues, filter: InboxFilter(personID: f.helen)).total] }
        _ = try await f.store.importObservations(f.plan(file("1")))
        var plan = try await f.plan(file("2")); XCTAssertEqual(plan.changedCount, 2); XCTAssertEqual(plan.changesApplied, 0, "kept as they are")
        _ = try await f.store.importObservations(plan)
        // Each is told by its bird, day and place, not by the number of the checklist they share.
        let entries = try await f.store.inbox(.sourceConflicts).entries
        XCTAssertEqual(Set(entries.compactMap { $0.source?.scientificName }), ["Alcedo atthis", "Vulpes vulpes"]); XCTAssertEqual(entries[0].source?.observedOn, "2026-10-18"); XCTAssertEqual(entries[0].source?.location, "[TEST FIXTURE] 地点")
        _ = try await f.store.importObservations(f.plan(file("3")))
        var now = try await waiting(); XCTAssertEqual(now, [2, 0], "kept again, not counted twice")
        do { _ = try await f.store.runObservationImport(f.plan(file("4")), failAfter: 1); XCTFail("Expected rollback") } catch { }
        // Another account's says nothing about this one's.
        let theirs = try await f.store.previewObservationImport(file("1"), accountID: f.wendyAccount, observerIDs: [f.wendy]); _ = try await f.store.importObservations(theirs)
        now = try await waiting(); XCTAssertEqual(now, [2, 1])
        plan = try await f.plan(file("4"), policy: .updateSource); XCTAssertEqual(plan.changesApplied, 2); _ = try await f.store.importObservations(plan)
        now = try await waiting(); XCTAssertEqual(now, [0, 0])
    }

    /// The name a species' records do not agree with it about is found by the records; without any, by what it is matched to.
    func testTheNameBehindAMismatchIsFound() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo atthis")]))))
        let own = try await f.store.createTaxon(TaxonFields(scientificName: "Alcedo atthis")).id, other = try await f.store.createTaxon(TaxonFields(scientificName: "Ceryle rudis")).id
        let mapping = try await f.store.taxonMappings()[0]
        try await f.store.confirmTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: own)
        // Matched to another species behind the records' back.
        let db = try SQLiteConnection(url: f.root.appendingPathComponent("atlas.sqlite")); try db.execute("UPDATE taxon_source_mappings SET taxon_id=? WHERE id=?", [.text(other.uuidString), .text(mapping.id.uuidString)]); try db.close()
        for taxon in [own, other] { let found = try await f.store.mappingInQuestion(taxonID: taxon); XCTAssertEqual(found, mapping.id) }
        let none = try await f.store.mappingInQuestion(taxonID: UUID()); XCTAssertNil(none)
        // Two members' records under two names: each is led to the name they recorded.
        let theirs = try await f.store.previewObservationImport(ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo atthis bengalensis", id: "S_TEST_2")])), accountID: f.wendyAccount, observerIDs: [f.wendy]); _ = try await f.store.importObservations(theirs)
        let wide = try await f.store.taxonMappings().first { $0.fields.originalScientificName == "Alcedo atthis bengalensis" }
        let again = try SQLiteConnection(url: f.root.appendingPathComponent("atlas.sqlite")); try again.execute("UPDATE observations SET taxon_id=?,identification_status='confirmed'", [.text(own.uuidString)]); try again.close()
        for (person, name) in [(f.helen, mapping.id), (f.wendy, wide?.id)] { let found = try await f.store.mappingInQuestion(taxonID: own, personID: person); XCTAssertEqual(found, name) }
    }

    func testChangedSourceFileAndWrongLibraryAreRejected() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let url = f.temp.url.appendingPathComponent("TEST FIXTURE.csv")
        try CSVFixture.data([CSVFixture.row(name: "Alcedo atthis")]).write(to: url)
        let plan = try await f.plan(ObservationCSVImporter.read(url))
        try Data("changed".utf8).write(to: url)
        do { _ = try await f.store.importObservations(plan); XCTFail("Source changed") } catch ObservationImportError.sourceChanged { }
        let other = try LibraryStore(root: f.temp.url.appendingPathComponent("other"))
        do { _ = try await other.importObservations(plan); XCTFail("Wrong library") } catch ObservationImportError.stalePreview { }
        assertCSVEqual(try await f.store.snapshot().inventory.observations, 0)
    }

    /// eBird's download arrives as a zip: it reads as the CSV inside, and checking the source again before writing finds it unchanged.
    func testDownloadStillInItsZipImportsAsTheCSVInside() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let csv = f.temp.url.appendingPathComponent("MyEBirdData.csv"), zip = f.temp.url.appendingPathComponent("download.zip")
        let data = CSVFixture.data((1...40).map { CSVFixture.row(name: "Alcedo atthis", id: "S\(1000 + $0)") })
        try data.write(to: csv)
        let tool = Process(); tool.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); tool.currentDirectoryURL = f.temp.url
        tool.arguments = ["-q", zip.path, "MyEBirdData.csv"]; try tool.run(); tool.waitUntilExit()
        XCTAssertLessThan(try Data(contentsOf: zip).count, data.count, "deflated")
        let read = try ObservationCSVImporter.read(zip), plain = try ObservationCSVImporter.read(csv)
        XCTAssertEqual(read.sha256, plain.sha256); XCTAssertEqual(read.rows.count, 40); XCTAssertEqual(read.format, .ebirdMyData)
        let result = try await f.store.importObservations(await f.plan(read))
        XCTAssertEqual(result.inserted, 40)
    }

    func testArchiveWithoutOneClearCSVOrWithDamagedBytesIsRefused() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        func archive(_ names: [String]) throws -> URL {
            for name in names { try Data((name + "\n" + String(repeating: "a,b\n", count: 200)).utf8).write(to: temp.url.appendingPathComponent(name)) }
            let zip = temp.url.appendingPathComponent(UUID().uuidString + ".zip")
            let tool = Process(); tool.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); tool.currentDirectoryURL = temp.url
            tool.arguments = ["-q", zip.path] + names; try tool.run(); tool.waitUntilExit(); return zip
        }
        XCTAssertThrowsError(try CSVReader.read(archive(["note.txt"])))
        XCTAssertThrowsError(try CSVReader.read(archive(["a.csv", "b.csv"])))
        XCTAssertNoThrow(try CSVReader.read(archive(["a.csv", "MyEBirdData.csv"])))
        var bytes = try Data(contentsOf: archive(["only.csv"])); bytes[70] ^= 0xff
        XCTAssertThrowsError(try ZipArchive.csv(in: bytes)); XCTAssertThrowsError(try ZipArchive.csv(in: bytes.prefix(40)))
    }

    func testINaturalistAccountIdentityStandaloneObservationAndPrivacy() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var fields = SourceAccountFields(personID: f.helen, source: .inaturalist, username: "inat_test_fixture"); fields.externalUserID = "12345"
        let account = try await f.store.createSourceAccount(fields)
        var row = CSVFixture.inatRow(); row["coordinates_obscured"] = "true"
        let file = try ObservationCSVImporter.parse(CSVFixture.inatData([row]))
        let plan = try await f.store.previewObservationImport(file, accountID: account.id, observerIDs: [f.helen, f.wendy])
        assertCSVEqual(try await f.store.importObservations(plan).inserted, 1)
        let observation = try await f.store.observations()[0]
        XCTAssertNil(observation.fields.checklistID)
        XCTAssertEqual(observation.fields.sourceRecordID, "123456789")
        assertCSVEqual(try await f.store.locations()[0].fields.coordinatePrecision, .obscured)
        assertCSVEqual(try await f.store.observers().count, 2)
        row["user_login"] = "someone_else_fixture"
        let wrong = try ObservationCSVImporter.parse(CSVFixture.inatData([row]))
        assertCSVEqual(try await f.store.previewObservationImport(wrong, accountID: account.id, observerIDs: [f.helen]).invalidCount, 1)
    }

    func testTaxonomyRequiresExplicitMappingAndCrossPlatformMergeIsManual() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo atthis")]))))
        let inatAccount = try await f.store.createSourceAccount(SourceAccountFields(personID: f.wendy, source: .inaturalist, username: "inat_test_fixture"))
        let inat = try ObservationCSVImporter.parse(CSVFixture.inatData([CSVFixture.inatRow()]))
        let inatPlan = try await f.store.previewObservationImport(inat, accountID: inatAccount.id, observerIDs: [f.wendy])
        _ = try await f.store.importObservations(inatPlan)
        let mappings = try await f.store.taxonMappings()
        XCTAssertEqual(mappings.count, 2)
        assertCSVEqual(try await f.store.taxa().count, 0)
        XCTAssertNil(mappings.first { $0.fields.source == .ebird }?.fields.sourceTaxonID)
        let species = try await f.store.createTaxon(TaxonFields(scientificName: "Alcedo atthis"))
        for mapping in mappings { try await f.store.confirmTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: species.id) }
        assertCSVEqual(try await f.store.observationSummary().observedSpeciesCount, 1)
        assertCSVEqual(try await f.store.observationSummary(personID: f.helen).observedSpeciesCount, 1)
        assertCSVEqual(try await f.store.observationSummary(personID: f.wendy).observedSpeciesCount, 1)
        do { try await f.store.confirmTaxonMapping(id: mappings[0].id, expectedRevision: 1, existingTaxonID: species.id); XCTFail("Stale confirmation") } catch { }
    }

    func testJournalFiltersPaginationAndGenusDoesNotCountAsSpecies() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let file = try ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo"), CSVFixture.row(name: "Vulpes vulpes", id: "S_TEST_2")]))
        _ = try await f.store.importObservations(f.plan(file))
        let mapping = try await f.store.taxonMappings().first { $0.fields.originalScientificName == "Alcedo" }!
        var genus = TaxonFields(scientificName: "Alcedo"); genus.rank = .genus
        try await f.store.confirmTaxonMapping(id: mapping.id, expectedRevision: 1, newTaxon: genus)
        assertCSVEqual(try await f.store.observationSummary().observedSpeciesCount, 0)
        var filter = ObservationJournalFilter(); filter.personID = f.wendy
        assertCSVEqual(try await f.store.observationJournal(filter).total, 0)
        filter.personID = f.helen; filter.search = "Vulpes"
        assertCSVEqual(try await f.store.observationJournal(filter).total, 1)
        filter.search = "[TEST FIXTURE] 地点"; filter.fromDate = "2026-10-18"; filter.throughDate = "2026-10-18"
        let page = try await f.store.observationJournal(filter, limit: 1)
        XCTAssertEqual(page.total, 2); XCTAssertEqual(page.entries.count, 1)
        filter.fromDate = "2026-10-19"
        do { _ = try await f.store.observationJournal(filter); XCTFail("Invalid date range") } catch { }
    }
}

final class MemberImportListTests: XCTestCase {
    /// 整理 lists the imports made with a member's own accounts, each with the account it used.
    func testImportsAreListedForTheMemberWhoseAccountWasUsed() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo atthis")]))))
        let file = try ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Ardea alba", id: "S_TEST_2")]))
        _ = try await f.store.importObservations(try await f.store.previewObservationImport(file, accountID: f.wendyAccount, observerIDs: [f.wendy], policy: .keepExisting))
        let all = try await f.store.observationImportBatches()
        let helen = try await f.store.observationImportBatches(personID: f.helen), wendy = try await f.store.observationImportBatches(personID: f.wendy)
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(helen.map(\.sourceAccountID), [f.helenAccount])
        XCTAssertEqual(wendy.map(\.sourceAccountID), [f.wendyAccount])
    }
}

struct CSVImportFixture: Sendable {
    let temp: TemporaryDirectory
    let root: URL
    let store: LibraryStore
    let helen: UUID
    let wendy: UUID
    let helenAccount: UUID
    let wendyAccount: UUID
    init() async throws {
        temp = try TemporaryDirectory(); root = temp.url.appendingPathComponent("library")
        store = try await LibraryStore.openWithFamily(root: root)
        let people = try await store.snapshot().people
        helen = people.first { $0.photographerCode == "HC" }!.id; wendy = people.first { $0.photographerCode == "WC" }!.id
        helenAccount = try await store.createSourceAccount(SourceAccountFields(personID: helen, source: .ebird, username: "TEST FIXTURE HC")).id
        wendyAccount = try await store.createSourceAccount(SourceAccountFields(personID: wendy, source: .ebird, username: "TEST FIXTURE WC")).id
    }
    func plan(_ file: ObservationImportFile, policy: ObservationChangePolicy = .keepExisting) async throws -> ObservationImportPlan {
        try await store.previewObservationImport(file, accountID: helenAccount, observerIDs: [helen], policy: policy)
    }
}

func assertCSVEqual<T: Equatable>(_ actual: T, _ expected: T, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(actual, expected, file: file, line: line)
}
