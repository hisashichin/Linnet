import Foundation
import XCTest
@testable import NatureAtlasCore

final class ObservationCalendarTests: XCTestCase, @unchecked Sendable {
    func testLocalDaysLeapYearsAndExplicitTimePrecision() throws {
        XCTAssertNotNil(JournalLocalDate.date("2024-02-29")); XCTAssertNil(JournalLocalDate.date("2023-02-29"))
        XCTAssertNil(JournalLocalDate.date("2026-02-30")); XCTAssertNil(JournalLocalDate.date("2026-2-03")); XCTAssertNil(JournalLocalDate.date("0000-01-01"))
        XCTAssertEqual(JournalLocalDate.monthInterval("2026-12")?.end, "2027-01-01")
        XCTAssertNil(JournalLocalDate.monthInterval("2026-13"))
        var f = ObservationFields(observedOn: "2026-10-18")
        var value = ObservationTimePresentation(f)
        XCTAssertEqual(value.time, "时间未记录"); XCTAssertFalse(value.hasTime); XCTAssertEqual(value.zone, "时区未知")
        f.observedTime = "00:00:00"; f.utcOffsetMinutes = 540; value = ObservationTimePresentation(f)
        XCTAssertTrue(value.hasTime); XCTAssertEqual(value.time,"00:00:00"); XCTAssertEqual(value.zone,"UTC+09:00")
        f.observedTime = "25:00"; XCTAssertFalse(ObservationTimePresentation(f).hasTime)
        f.observedOn = "unknown"; XCTAssertEqual(ObservationTimePresentation(f).date,"日期未知")
    }
    func testTimeZonesAndDSTNeverMoveLocalCalendarDay() async throws {
        let f = try await JournalFixture(); defer { f.temp.remove() }
        _ = try await f.observe(day:"2026-11-01",time:"01:30:00",offset:-240)
        _ = try await f.observe(day:"2026-11-01",time:"01:30:00",offset:-300)
        _ = try await f.observe(day:"2026-11-01",time:"23:30:00",offset:-600)
        _ = try await f.observe(day:"2026-11-02",time:"00:30:00",offset:840)
        let month = try await f.store.observationCalendar(month:"2026-11")
        XCTAssertEqual(month.days.map(\.observationCount),[3,1]); XCTAssertEqual(month.observationCount,4)
        let page = try await f.store.observationJournal()
        XCTAssertEqual(page.entries.first?.observation.fields.observedOn,"2026-11-02")
        XCTAssertEqual(page.entries.first.map { ObservationTimePresentation($0.observation.fields).zone },"UTC+14:00")
    }
    func testIndependentChecklistsSharedObserversAndSamePlaceNeverMerge() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let rows = [CSVFixture.row(name:"Alcedo atthis",id:"S_CAL_1"),CSVFixture.row(name:"Vulpes vulpes",id:"S_CAL_1"),CSVFixture.row(name:"Alcedo atthis",id:"S_CAL_2")]
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data(rows))))
        let page = try await f.store.observationJournal()
        let month = try await f.store.observationCalendar(month:"2026-10")
        XCTAssertEqual(page.total,3); XCTAssertEqual(Set(page.entries.map(\.id)).count,3)
        XCTAssertEqual(month.days.first?.observationCount,3); XCTAssertEqual(month.days.first?.checklistCount,2)
        XCTAssertEqual(Set(page.entries.compactMap { $0.observation.fields.checklistID }).count,2)
    }
    func testFiltersScopeAndPaginationAgreeWithMonthlyCounts() async throws {
        let f = try await JournalFixture(); defer { f.temp.remove() }
        let third = try await f.store.savePerson(PersonInput(displayName:"Akira Mori",photographerCode:"AM"))
        _ = try await f.observe(day:"2026-10-03",owners:[f.people[0].id,f.people[1].id])
        _ = try await f.observe(day:"2026-10-03",owners:[third.id])
        _ = try await f.observe(day:"2026-10-04",owners:[f.people[0].id])
        _ = try await f.observe(day:"2026-11-01",owners:[third.id])
        var filter = ObservationJournalFilter(); filter.personIDs = Set(f.people.map(\.id) + [third.id]); filter.fromDate = "2026-10-01"; filter.throughDate = "2026-10-31"
        let page = try await f.store.observationJournal(filter,limit:1), month = try await f.store.observationCalendar(filter,month:"2026-10")
        XCTAssertEqual(page.total,3); XCTAssertEqual(month.observationCount,3)
        let second = try await f.store.observationJournal(filter,limit:1,offset:1); XCTAssertNotEqual(page.entries.first?.id,second.entries.first?.id)
        filter.personIDs = Set(f.people.map(\.id)); assertJournalEqual(try await f.store.observationCalendar(filter,month:"2026-10").observationCount,2)
        filter.personID = third.id; assertJournalEqual(try await f.store.observationJournal(filter).total,1)
        filter.personID = nil; filter.personIDs = []; assertJournalEqual(try await f.store.observationJournal(filter).total,0)
        filter.fromDate = "2026-11-01"; filter.throughDate = "2026-10-01"
        do { _ = try await f.store.observationCalendar(filter,month:"2026-10"); XCTFail("Invalid range must throw") } catch {}
    }
    func testLocalizedSearchAndMissingDatesRemainExplicit() async throws {
        let f = try await JournalFixture(); defer { f.temp.remove() }
        var tf = TaxonFields(scientificName:"Calendar aves"); tf.chineseName = "日历测试鸟"; tf.japaneseName = "テスト"; tf.lineage.className = "Aves"
        let taxon = try await f.store.createTaxon(tf)
        let dated = try await f.observe(day:"2026-10-05",taxon:taxon)
        let legacy = try await f.observe(day:"2026-10-06")
        let db = try f.database(); defer { try? db.close() }
        try db.execute("UPDATE observations SET observed_on='unknown' WHERE id=?",[.text(legacy.id.uuidString)])
        var filter = ObservationJournalFilter(); filter.search = "日历测试鸟"
        let found = try await f.store.observationJournal(filter); XCTAssertEqual(found.entries.map(\.id),[dated.id]); XCTAssertEqual(found.entries.first?.taxon?.id,taxon.id)
        filter.search = ""; filter.groups = [.birds]
        assertJournalEqual(try await f.store.observationCalendar(filter,month:"2026-10").observationCount,1)
        let all = try await f.store.observationCalendar(month:"2026-10")
        XCTAssertEqual(all.unknownDateCount,1); XCTAssertEqual(all.observationCount,1)
        let list = try await f.store.observationJournal(); XCTAssertEqual(list.entries.last?.id,legacy.id)
        filter.groups = []; filter.direction = .ascending
        assertJournalEqual(try await f.store.observationJournal(filter).entries.last?.id,legacy.id)
    }
    func testThumbnailsRequireThisObservationAndConfirmedPersonalIdentity() async throws {
        let f = try await JournalFixture(); defer { f.temp.remove() }
        let taxon = try await f.store.createTaxon(TaxonFields(scientificName:"Thumbnail aves"))
        let a = try await f.observe(day:"2026-10-01",owners:f.people.map(\.id),taxon:taxon), b = try await f.observe(day:"2026-10-02",taxon:taxon)
        let url = f.temp.url.appendingPathComponent("TEST FIXTURE.jpg")
        try JPEGFixture.write(url)
        var draft = JPEGImportDraft(source:try JPEGInspector.inspect(url)); draft.photographerID = f.people[0].id
        _ = try await f.store.importJPEGs([draft]); let photo = try await f.store.readyPhotos()[0]
        _ = try await f.store.associatePhotoWithObservation(PhotoObservationFields(photoID:photo.id,observationID:a.id))
        var page = try await f.store.observationJournal(); XCTAssertTrue(page.entries.allSatisfy { $0.thumbnailPhotoID == nil })
        var edit = PhotoEdit(); edit.taxa = [.identify(taxon.id,.confirmed)]
        let token = try await f.store.photoDetail(id:photo.id).editToken
        _ = try await f.store.editPhotos([token],edit:edit)
        page = try await f.store.observationJournal()
        XCTAssertEqual(page.entries.first { $0.id == a.id }?.thumbnailPhotoID,photo.id)
        XCTAssertNil(page.entries.first { $0.id == b.id }?.thumbnailPhotoID,"Another observation must not borrow a species cover")
        var filter = ObservationJournalFilter(); filter.personID = f.people[1].id
        assertJournalEqual(try await f.store.observationJournal(filter).total,1)
        // A shared observation does not borrow another member's photographic evidence.
        assertJournalTrue(try await f.store.observationJournal(filter).entries.allSatisfy { $0.thumbnailPhotoID == nil })
        var photos = PhotoBrowseFilter(); photos.observationID = a.id
        assertJournalEqual(try await f.store.browsePhotos(photos).total,1)
        photos.observationID = b.id; assertJournalEqual(try await f.store.browsePhotos(photos).total,0)
        edit.taxa = [.remove(taxon.id)]
        let nextToken = try await f.store.photoDetail(id:photo.id).editToken
        _ = try await f.store.editPhotos([nextToken],edit:edit)
        assertJournalTrue(try await f.store.observationJournal().entries.allSatisfy { $0.thumbnailPhotoID == nil })
    }
    func testReadOnlyRestartAndBackupRestore() async throws {
        let f = try await JournalFixture(); defer { f.temp.remove() }
        _ = try await f.observe(day:"2024-02-29",time:"14:00:00")
        let before = try await f.store.observations(), links = try await f.store.observers()
        _ = try await f.store.observationJournal(); _ = try await f.store.observationCalendar(month:"2024-02")
        assertJournalEqual(try await f.store.observations(),before); assertJournalEqual(try await f.store.observers(),links)
        let backup = try await f.store.createBackup(at:f.temp.url.appendingPathComponent("Backup"))
        let restored = try LibraryBackup.restore(backup,to:f.temp.url.appendingPathComponent("Restored"))
        let store = try await LibraryStore.openWithFamily(root:restored.root,mode:.existing)
        assertJournalEqual(try await store.observationCalendar(month:"2024-02").observationCount,1); try await store.close()
        try await f.store.close(); let reopened = try await LibraryStore.openWithFamily(root:f.root,mode:.existing)
        assertJournalEqual(try await reopened.observationJournal().entries.map(\.id),before.map(\.id)); try await reopened.close()
    }
    func testLargeMonthUsesBatchAggregationAndBoundedPage() async throws {
        let f = try await JournalFixture(); defer { f.temp.remove() }
        let seed = try await f.observe(day:"2026-10-03")
        let db = try f.database(); defer { try? db.close() }
        let columns = try db.query("PRAGMA table_info(observations)").map { try $0.string("name") }
        let select = columns.map { $0 == "id" ? "?" : "\"" + $0 + "\"" }.joined(separator:",")
        try db.transaction {
            for _ in 0..<9999 {
                let id = UUID()
                try db.execute("INSERT INTO observations SELECT \(select) FROM observations WHERE id=?",[.text(id.uuidString),.text(seed.id.uuidString)])
                try db.execute("INSERT INTO observation_observers(id,observation_id,person_id,created_at,updated_at,revision,origin_device_id,deleted_at) SELECT ?,?,person_id,created_at,updated_at,revision,origin_device_id,deleted_at FROM observation_observers WHERE observation_id=?",
                               [.text(UUID().uuidString),.text(id.uuidString),.text(seed.id.uuidString)])
            }
        }
        var filter = ObservationJournalFilter(); filter.personIDs = Set(f.people.map(\.id))
        let start = Date()
        let month = try await f.store.observationCalendar(filter,month:"2026-10"), page = try await f.store.observationJournal(filter,limit:200)
        let seconds = Date().timeIntervalSince(start)
        print("JOURNAL_PERFORMANCE 10000 owned observations, joint month + 200 enriched rows: \(seconds)s")
        XCTAssertEqual(month.observationCount,10000); XCTAssertEqual(page.total,10000); XCTAssertEqual(page.entries.count,200)
        XCTAssertLessThan(seconds,5)
    }
}

private struct JournalFixture {
    let temp: TemporaryDirectory
    let root: URL
    let store: LibraryStore
    let people: [Person]
    init() async throws {
        temp = try TemporaryDirectory(); root = temp.url.appendingPathComponent("Library")
        store = try await LibraryStore.openWithFamily(root:root); people = try await store.snapshot().people
    }
    func database() throws -> SQLiteConnection { try SQLiteConnection(url:root.appendingPathComponent("atlas.sqlite")) }
    func observe(day:String, time:String? = nil, offset:Int64? = nil, owners:[UUID]? = nil, taxon:Taxon? = nil) async throws -> Observation {
        var fields = ObservationFields(observedOn:day); fields.observedTime = time; fields.utcOffsetMinutes = offset
        fields.originalCommonName = "TEST FIXTURE"; fields.taxonID = taxon?.id; fields.identificationStatus = taxon == nil ? .unidentified : .confirmed
        return try await store.createObservation(fields,observerIDs:owners ?? [people[0].id])
    }
}

private func assertJournalEqual<T: Equatable>(_ value: T, _ expected: T, file: StaticString = #filePath, line: UInt = #line) { XCTAssertEqual(value, expected, file: file, line: line) }
private func assertJournalTrue(_ value: Bool, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(value, file: file, line: line) }
