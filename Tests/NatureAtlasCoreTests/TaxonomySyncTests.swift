import Foundation
import XCTest
@testable import NatureAtlasCore

private actor TaxonomyTransportStub: TaxonomyHTTPTransport {
    var responses: [TaxonomyHTTPResponse]
    var count = 0
    init(_ responses: [TaxonomyHTTPResponse]) { self.responses = responses }
    func get(_ url: URL) async throws -> TaxonomyHTTPResponse {
        count += 1
        guard !responses.isEmpty else { throw URLError(.notConnectedToInternet) }
        return responses.removeFirst()
    }
}

/// eBird's list of species as its service gives it: whole, or those asked for.
private actor EBirdListStub: TaxonomyHTTPTransport {
    let count: Int, name: @Sendable (Int) -> String
    var asked: [String] = []
    init(count: Int, name: @escaping @Sendable (Int) -> String) { self.count = count; self.name = name }
    func get(_ url: URL) async throws -> TaxonomyHTTPResponse {
        asked.append(url.absoluteString)
        if url.path.hasSuffix("versions") { return TaxonomyHTTPResponse(data: Data(#"[{"authorityVer":2026,"latest":true}]"#.utf8)) }
        let query = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
        let wanted = query["species"].map { Set($0.split(separator: ",").map(String.init)) }
        let prefix = ["zh_SIM": "试鸟", "ja": "試鳥"][query["locale"]!] ?? "Test Bird "
        let rows: [[String: Any]] = (0..<count).filter { wanted?.contains("test\($0)") ?? true }.map {
            ["speciesCode": "test\($0)", "sciName": name($0), "comName": prefix + String($0), "category": "species", "order": "Passeriformes", "familySciName": "Testidae"]
        }
        return TaxonomyHTTPResponse(data: try JSONSerialization.data(withJSONObject: rows))
    }
}

final class TaxonomySyncTests: XCTestCase, @unchecked Sendable {
    func fixture(_ name: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent("Fixtures/TaxonomySync/" + name + ".json"))
    }
    func squirrel(_ mutation: ((inout [String: Any]) -> Void)? = nil) throws -> TaxonomyRemoteRecord {
        var data = try fixture("inaturalist-46017")
        if let mutation {
            var root = try JSONSerialization.jsonObject(with: data) as! [String: Any], results = root["results"] as! [[String: Any]]
            mutation(&results[0]); root["results"] = results; data = try JSONSerialization.data(withJSONObject: root)
        }
        return try TaxonomyAPIParser.inaturalist(data, url: URL(string: "https://api.inaturalist.org/v1/taxa/46017?all_names=true")!, expectedID: "46017", expectedName: "Sciurus carolinensis")
    }
    func target(_ record: TaxonomyRemoteRecord, taxonID: UUID? = nil, externalID: String? = "46017") -> TaxonomySyncTarget {
        TaxonomySyncTarget(provider: record.provider, externalID: externalID, version: record.version, conceptID: record.conceptID, scientificName: record.scientificName, lineage: record.lineage, taxonID: taxonID)
    }
    /// Everyday changes never push out the copies made before an upgrade, and a file the app did not name is not its to remove.
    func testEverydaySnapshotsLeaveUpgradeOnesAndOtherFilesAlone() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url), folder = temp.url.appendingPathComponent("Snapshots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let others = ["0000-my-own-copy.sqlite", "atlas 副本.sqlite", "20200101-000000-000-taxonomy-update.sqlite.zip"]
        for name in others { try Data("kept".utf8).write(to: folder.appendingPathComponent(name)) }
        // A folder of that very name is no snapshot either.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("20200101-000000-001-taxonomy-update.sqlite"), withIntermediateDirectories: true)
        let upgrade = try await store.safetySnapshot("before-v12"), first = try await store.safetySnapshot("preferred-name")
        for _ in 0..<3 { _ = try await store.safetySnapshot("preferred-name") }
        _ = try await store.safetySnapshot("reidentification")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path), "five everyday ones, of any sort")
        _ = try await store.safetySnapshot("taxonomy-update")
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path), "the sixth takes the oldest away")
        XCTAssertTrue(FileManager.default.fileExists(atPath: upgrade.path))
        for _ in 0..<5 { _ = try await store.safetySnapshot("before-v13") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: upgrade.path), "upgrades are counted among themselves")
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        XCTAssertTrue(names.isSuperset(of: others)); XCTAssertEqual(names.count, 10 + others.count + 1)
        try await store.close()
    }

    /// Before an automatic change the database alone is copied into the library's Snapshots folder (no works, nothing
    /// beside the library), and only the newest five stay.
    func testSafetySnapshotsHoldTheDatabaseOnlyAndKeepTheNewestFive() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url)
        var made: [URL] = []
        for _ in 0..<7 { made.append(try await store.safetySnapshot("test")); try await Task.sleep(for: .milliseconds(5)) }
        let folder = temp.url.appendingPathComponent("Snapshots")
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(kept.count, LibraryStore.safetySnapshotsKept)
        XCTAssertEqual(kept, made.suffix(5).map(\.lastPathComponent))
        XCTAssertTrue(kept.allSatisfy { $0.hasSuffix("-test.sqlite") })
        let header = try Data(contentsOf: made.last!).prefix(15)
        XCTAssertEqual(String(decoding: header, as: UTF8.self), "SQLite format 3")
        let beside = try FileManager.default.contentsOfDirectory(atPath: temp.url.deletingLastPathComponent().path)
        XCTAssertFalse(beside.contains { $0.contains("Backup") && $0.hasPrefix(temp.url.lastPathComponent) })
        try await store.close()
    }

    func testAReviewWaitsOnlyWhileRecordsStillUseItsSpecies() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url)
        var fields = TaxonFields(scientificName: "Myophonus caeruleus"); fields.chineseName = "紫啸鸫"
        let taxon = try await store.createTaxon(fields)
        var observation = ObservationFields(observedOn: "2025-11-02"); observation.taxonID = taxon.id
        let observer = try await store.snapshot().people[0].id
        let record = try await store.createObservation(observation, observerIDs: [observer])
        do {
            let db = try SQLiteConnection(url: temp.url.appendingPathComponent("atlas.sqlite")); defer { try? db.close() }
            try db.execute("INSERT INTO taxonomy_documents(id,provider,external_id,taxonomy_version,fetched_at,expires_at,source_url,license,sha256,record_json) VALUES ('doc','ebird','blwthr1','2026','2026-01-01','2027-01-01','https://example.org','test','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','{}')")
            try db.execute("INSERT INTO taxonomy_reviews(id,taxon_id,provider,external_id,kind,reason,document_id,blocks_identity,created_at) VALUES ('r1',?,'ebird','blwthr1','nonSpecies','来源分类不在 species 级别','doc',1,'2026-01-01')", [.text(taxon.id.uuidString)])
        }
        var pending = try await store.taxonomyPendingReviewDetails()
        XCTAssertEqual(pending.map(\.kind), [.nonSpecies]); XCTAssertEqual(pending.first?.chineseName, "紫啸鸫")
        var status = try await store.taxonomySourceStatus().first { $0.provider == .ebird }
        XCTAssertEqual(status?.pendingReviews, 1)
        // The record is changed on eBird and imported again: its species has no records left, so nothing waits.
        do {
            let db = try SQLiteConnection(url: temp.url.appendingPathComponent("atlas.sqlite")); defer { try? db.close() }
            try db.execute("UPDATE observations SET deleted_at='2026-02-01', revision=revision+1 WHERE id=?", [.text(record.id.uuidString)])
        }
        pending = try await store.taxonomyPendingReviewDetails()
        XCTAssertTrue(pending.isEmpty)
        status = try await store.taxonomySourceStatus().first { $0.provider == .ebird }
        XCTAssertEqual(status?.pendingReviews, 0)
    }

    func testACustomNameIsOnlyForALanguageWithoutAnOfficialOne() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url)
        var fields = TaxonFields(scientificName: "Phalacrocorax carbo"); fields.chineseName = "普通鸬鹚"
        let taxon = try await store.createTaxon(fields)
        try await store.setCustomTaxonomyName(taxonID: taxon.id, language: "zh-Hans", name: "  鸬鹚 ")
        try await store.setCustomTaxonomyName(taxonID: taxon.id, language: "zh-Hans", name: "鸬鹚") // the same name again adds nothing
        let options = try await store.taxonomyNameOptions(taxonID: taxon.id)
        XCTAssertEqual(options.map(\.name), ["鸬鹚"]); XCTAssertEqual(options.first?.source, "manual"); XCTAssertEqual(options.first?.isPreferred, true)
        let saved = try await store.taxa(limit: 10).first { $0.id == taxon.id }
        XCTAssertEqual(saved?.fields.chineseName, "鸬鹚")
        do { try await store.setCustomTaxonomyName(taxonID: taxon.id, language: "fr", name: "Grand Cormoran"); XCTFail() } catch {}
        // A language with an official name keeps it: one's own name is refused there.
        _ = try await store.createTaxonName(TaxonNameFields(taxonID: taxon.id, name: "カワウ", language: "ja", kind: .common, source: "taxonomy|ebird|grecor|2025"))
        do { try await store.setCustomTaxonomyName(taxonID: taxon.id, language: "ja", name: "ウ"); XCTFail("an official name is not overridden") } catch {}
        do { try await store.setCustomTaxonomyName(taxonID: taxon.id, language: "ja", name: "   "); XCTFail() } catch {}
        try await store.close()
    }

    func testOfficialINaturalistNamesAncestorsAndNoMediaProjection() throws {
        let record = try squirrel()
        XCTAssertEqual(record.scientificName, "Sciurus carolinensis"); XCTAssertEqual(record.rank, "species")
        XCTAssertEqual(record.version, "unversioned-api-v1"); XCTAssertEqual(record.lineage.className, "Mammalia")
        XCTAssertTrue(record.names.contains(TaxonomyVernacularName(language: "zh-Hans", name: "东美松鼠")))
        XCTAssertTrue(record.names.contains(TaxonomyVernacularName(language: "ja", name: "トウブハイイロリス")))
        XCTAssertFalse(record.evidenceJSON.contains("default_photo")); XCTAssertFalse(record.evidenceJSON.contains("wikipedia_summary"))
        XCTAssertThrowsError(try TaxonomyAPIParser.inaturalist(fixture("inaturalist-46017"), url: record.sourceURL, expectedID: "999999", expectedName: record.scientificName))
    }
    func testNoTranslationIsInventedAndInactiveOrProvisionalIsNotAccepted() throws {
        let record = try squirrel { item in item["names"] = [["name": "Eastern Gray Squirrel", "locale": "en", "is_valid": true, "position": 0]] }
        XCTAssertEqual(record.names.map(\.language), ["en"])
        XCTAssertEqual(try squirrel { $0["is_active"] = false }.status, "inactive")
        XCTAssertEqual(try squirrel { $0["provisional"] = true }.status, "inactive")
    }
    func testOfficialEBirdThreeLanguagesAndConceptCorroboration() throws {
        var lineage = TaxonomicLineage(); lineage.className = "Aves"; lineage.family = "Anatidae"; lineage.orderName = "Anseriformes"
        let target = TaxonomySyncTarget(provider: .ebird, externalID: "mallar3", version: "2025", conceptID: "explicit-test-reference", scientificName: "Anas platyrhynchos", lineage: lineage, taxonID: nil)
        let localized = try Dictionary(uniqueKeysWithValues: ["en", "zh-Hans", "ja"].map { ($0, try fixture("ebird-" + $0)) })
        let record = try XCTUnwrap(TaxonomyAPIParser.ebird(localized, targets: [target], version: "2025", url: URL(string: "https://api.ebird.org/v2/ref/taxonomy/ebird")!).first)
        XCTAssertTrue(record.names.contains(TaxonomyVernacularName(language: "zh-Hans", name: "绿头鸭")))
        XCTAssertTrue(record.names.contains(TaxonomyVernacularName(language: "ja", name: "マガモ")))
        XCTAssertEqual(record.conceptID, target.conceptID)
        let wrong = TaxonomySyncTarget(provider: .ebird, externalID: "mallar3", version: "2025", conceptID: "test", scientificName: "Wrong species", lineage: lineage, taxonID: nil)
        XCTAssertNil(try TaxonomyAPIParser.ebird(localized, targets: [wrong], version: "2025", url: record.sourceURL).first?.conceptID)
    }
    func testOfficialAuxiliaryVersionsAreNotTreatedAsCanonicalIdentity() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url)
        let gbif = try TaxonomyAPIParser.gbif(fixture("gbif-alcedo-atthis"), metadata: fixture("gbif-metadata"), url: URL(string: "https://api.gbif.org/v1/species/match")!)
        let col = try TaxonomyAPIParser.catalogueOfLife(fixture("col-alcedo-atthis"), metadata: fixture("col-metadata"), name: "Alcedo atthis", url: URL(string: "https://api.checklistbank.org/dataset/316691/nameusage/search")!)
        XCTAssertEqual(gbif.externalID, "2475532"); XCTAssertTrue(gbif.version.hasPrefix("2023-08-28"))
        XCTAssertEqual(col.version, "2026-10-16 XR"); XCTAssertTrue(col.externalID.hasPrefix("316691:"))
        let preview = try await store.previewTaxonomySync([gbif, col].map { TaxonomySyncCandidate(target: target($0, externalID: nil), record: $0) })
        XCTAssertEqual(preview.applicableCount, 0); XCTAssertTrue(preview.rows.allSatisfy { $0.kind == .auxiliary && !$0.freezesIdentity })
        assertCSVEqual(try await store.taxa().count, 0); try await store.close()
    }
    func testNamesPreserveUserTextNumbersRawEvidenceAndConfirmedPhotoRules() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url), record = try squirrel()
        let people = try await store.snapshot().people
        var fields = TaxonFields(scientificName: record.scientificName); fields.status = .accepted; fields.lineage = record.lineage; fields.englishName = "User custom squirrel"
        let taxon = try await store.createTaxon(fields)
        var observation = ObservationFields(observedOn: "2020-01-01"); observation.taxonID = taxon.id; observation.identificationStatus = .confirmed
        let original = try await store.createObservation(observation, observerIDs: people.map(\.id))
        _ = try await store.assessLifeDexEvidence([LifeDexEvidenceSelection(kind: .observation, recordID: original.id)], disposition: .verified, reason: "Explicit isolated test evidence")
        let numbering = try await store.previewPersonalLifeDex(personIDs: people.map(\.id)); _ = try await store.applyPersonalLifeDex(previewID: numbering.id)
        let before = try await store.jointLifeDex(personIDs: people.map(\.id))
        let candidate = TaxonomySyncCandidate(target: target(record, taxonID: taxon.id), record: record)
        let plan = try await store.previewTaxonomySync([candidate]); XCTAssertEqual(plan.applicableCount, 1)
        let receipt = try await store.applyTaxonomySync(plan); XCTAssertEqual(receipt.createdTaxa, 0); XCTAssertEqual(receipt.associatedObservations, 0)
        let after = try await store.jointLifeDex(personIDs: people.map(\.id))
        XCTAssertEqual(before.map(\.id), after.map(\.id)); XCTAssertEqual(before.map { $0.personalEntries.map(\.number) }, after.map { $0.personalEntries.map(\.number) })
        assertCSVEqual(try await store.observations(), [original]); assertCSVEqual(try await store.photoTaxa().count, 0)
        let saved = try await store.taxa()[0]
        XCTAssertEqual(saved.fields.englishName, "User custom squirrel"); XCTAssertEqual(saved.fields.chineseName, "东美松鼠"); XCTAssertEqual(saved.fields.japaneseName, "トウブハイイロリス")
        XCTAssertTrue(after.allSatisfy { $0.personalEntries.allSatisfy { $0.representativePhoto == nil } })
        assertCSVEqual(try await store.applyTaxonomySync(plan).wasAlreadyApplied, true)
        let repeated = try await store.previewTaxonomySync([candidate]); XCTAssertEqual(repeated.applicableCount, 0)
        // The snapshot taken before the update is the database as it was: the species had no Chinese name yet.
        let snapshot = URL(fileURLWithPath: receipt.backupPath)
        XCTAssertEqual(snapshot.deletingLastPathComponent().lastPathComponent, "Snapshots")
        let old = try SQLiteConnection(url: snapshot, readOnly: true)
        let names = try old.query("SELECT chinese_name FROM taxa").map { try $0.optionalString("chinese_name") }
        XCTAssertEqual(names, [nil])
        try old.close(); try await store.close()
    }
    func testChangedSourcesFreezeWithoutAlteringOrDeletingPermanentNumbers() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url), record = try squirrel(), person = try await store.snapshot().people[0]
        var fields = TaxonFields(scientificName: record.scientificName); fields.status = .accepted; fields.lineage = record.lineage
        let taxon = try await store.createTaxon(fields)
        var observation = ObservationFields(observedOn: "2020-01-01"); observation.taxonID = taxon.id; observation.identificationStatus = .confirmed
        let evidence = try await store.createObservation(observation, observerIDs: [person.id])
        _ = try await store.assessLifeDexEvidence([LifeDexEvidenceSelection(kind: .observation, recordID: evidence.id)], disposition: .verified, reason: "Explicit isolated test")
        let number = try await store.previewPersonalLifeDex(personIDs: [person.id]); _ = try await store.applyPersonalLifeDex(previewID: number.id)
        let plan = try await store.previewTaxonomySync([TaxonomySyncCandidate(target: target(record, taxonID: taxon.id), record: record)])
        _ = try await store.applyTaxonomySync(plan)
        let history = try squirrel { $0["taxon_changes_count"] = ($0["taxon_changes_count"] as? Int ?? 0) + 1 }
        let retainedID = try await store.previewTaxonomySync([TaxonomySyncCandidate(target: target(history, taxonID: taxon.id), record: history)])
        XCTAssertEqual(retainedID.rows[0].kind, .identityConflict); XCTAssertTrue(retainedID.rows[0].freezesIdentity)
        let inactive = try squirrel { $0["is_active"] = false }
        let conflict = try await store.previewTaxonomySync([TaxonomySyncCandidate(target: target(inactive, taxonID: taxon.id), record: inactive)])
        XCTAssertTrue(conflict.rows[0].freezesIdentity); XCTAssertEqual(conflict.applicableCount, 0)
        _ = try await store.applyTaxonomySync(conflict)
        let current = try await store.personalLifeDex(personID: person.id)
        XCTAssertEqual(current.entries[0].number, 1); XCTAssertTrue(current.entries[0].state.reviewReasons.contains("concept_change"))
        let db = try SQLiteConnection(url: LibraryLayout(root: temp.url).database)
        XCTAssertThrowsError(try db.execute("DELETE FROM taxonomy_reviews")); XCTAssertThrowsError(try db.execute("DELETE FROM lifedex_entries"))
        XCTAssertThrowsError(try db.execute("UPDATE taxonomy_bindings SET external_id='changed'")); try db.close()
        try await store.close()
    }
    func testStalePreviewFailedBackupAndAmbiguousNewIdentitiesNeverChangeTaxa() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url), record = try squirrel()
        let plan = try await store.previewTaxonomySync([TaxonomySyncCandidate(target: target(record), record: record)])
        assertCSVEqual(try await store.taxa().count, 0)
        _ = try await store.createTaxon(TaxonFields(scientificName: "Changed after preview"))
        do { _ = try await store.applyTaxonomySync(plan); XCTFail("Stale preview") } catch TaxonomySyncError.stalePreview { }
        let genus = try squirrel { $0["rank"] = "genus" }
        let preview = try await store.previewTaxonomySync([TaxonomySyncCandidate(target: target(genus), record: genus)])
        XCTAssertEqual(preview.applicableCount, 0); XCTAssertEqual(preview.rows[0].kind, .nonSpecies)
        try await store.close()
    }
    func testManualNamesAndPreferredSourceStayPinnedDuringLaterSync() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url), record = try squirrel()
        let plan = try await store.previewTaxonomySync([TaxonomySyncCandidate(target: target(record), record: record)])
        _ = try await store.applyTaxonomySync(plan)
        var saved = try await store.taxa()[0], fields = saved.fields; fields.chineseName = "用户手动名称"
        saved = try await store.saveTaxon(fields, id: saved.id, expectedRevision: saved.metadata.revision)
        let option = try await store.taxonomyNameOptions(taxonID: saved.id).first { $0.language == "en" }!
        try await store.preferTaxonomyName(id: option.id)
        let later = try squirrel { item in var names = item["names"] as! [[String: Any]]; names.insert(["name": "New provider English", "locale": "en", "is_valid": true, "position": -1], at: 0); item["names"] = names }
        let update = try await store.previewTaxonomySync([TaxonomySyncCandidate(target: target(later, taxonID: saved.id), record: later)])
        XCTAssertEqual(update.rows[0].after?.chineseName, "用户手动名称"); XCTAssertEqual(update.rows[0].after?.englishName, option.name)
        try await store.close()
    }
    func testHTTPRetryRateLimitSingleFlightAndPermanentFailures() async throws {
        let body = Data("{}".utf8), url = URL(string: "https://api.inaturalist.org/v1/taxa/46017")!
        let transport = TaxonomyTransportStub([TaxonomyHTTPResponse(data: body, status: 429, retryAfter: 0), TaxonomyHTTPResponse(data: body)])
        let client = TaxonomyHTTPClient(transport: transport, interval: 0, sleep: { _ in })
        async let a = client.json(at: url)
        async let b = client.json(at: url)
        let responses = try await [a, b]; XCTAssertEqual(responses, [body, body]); assertCSVEqual(await transport.count, 2)
        let blocked = TaxonomyTransportStub([TaxonomyHTTPResponse(data: body, status: 429, retryAfter: 3600)])
        do { _ = try await TaxonomyHTTPClient(transport: blocked, interval: 0).json(at: url); XCTFail("Respect Retry-After") } catch TaxonomySyncError.throttled { }
        assertCSVEqual(await blocked.count, 1)
        let notFound = TaxonomyTransportStub([TaxonomyHTTPResponse(data: body, status: 404)])
        do { _ = try await TaxonomyHTTPClient(transport: notFound, interval: 0).json(at: url); XCTFail("404") } catch TaxonomySyncError.http(404) { }
        assertCSVEqual(await notFound.count, 1)
    }
    func testOfflineCacheSurvivesReopenAndDoesNotRequestNetwork() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        var store = try await LibraryStore.openWithFamily(root: temp.url); let record = try squirrel()
        var f = TaxonFields(scientificName: record.scientificName); f.lineage = record.lineage; f.status = .accepted
        let taxon = try await store.createTaxon(f), owner = try await store.snapshot().people[0]
        var observation = ObservationFields(observedOn: "2020-01-01"); observation.taxonID = taxon.id; observation.identificationStatus = .confirmed
        _ = try await store.createObservation(observation, observerIDs: [owner.id]); try await store.cacheTaxonomyRecord(record)
        var settings = TaxonomySyncSettings(); settings.offlineOnly = true; try await store.setTaxonomySyncSettings(settings); try await store.close()
        store = try await LibraryStore.openWithFamily(root: temp.url)
        let transport = TaxonomyTransportStub([]), client = TaxonomyHTTPClient(transport: transport, interval: 0)
        let preview = try await TaxonomySyncService(store: store, client: client).check(forceRefresh: true)
        XCTAssertEqual(preview.applicableCount, 1); assertCSVEqual(await transport.count, 0)
        // Automatic after import (on by default) works from the cache alone when offline.
        let receipt = try await TaxonomySyncService(store: store, client: client).afterImport()
        assertCSVEqual(receipt?.appliedTaxa, 1)
        assertCSVEqual(await transport.count, 0); try await store.close()
    }
    func testV7MigrationCreatesEmptyAdditiveTablesAndCompleteBackup() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let layout = LibraryLayout(root: temp.url), manifest = try layout.prepare()
        let db = try SQLiteConnection(url: layout.database); try SchemaMigrator.migrate(db, through: 7); try ConfigurationRepository.seedFamily(db, manifest: manifest)
        let original = try ArchiveRepository.insert(TaxonFields(scientificName: "Existing taxon"), into: db, origin: manifest.originDeviceID); try db.close()
        let store = try await LibraryStore.openWithFamily(root: temp.url)
        assertCSVEqual(try await store.snapshot().schemaVersion, SchemaMigrator.currentVersion); assertCSVEqual(try await store.taxa(), [original])
        let check = try SQLiteConnection(url: layout.database); XCTAssertEqual(try check.query("SELECT COUNT(*) n FROM taxonomy_documents")[0].integer("n"), 0)
        XCTAssertEqual(try check.query("SELECT COUNT(*) n FROM lifedex_entries")[0].integer("n"), 0); try check.close()
        let snapshots = try FileManager.default.contentsOfDirectory(at: temp.url.appendingPathComponent("Snapshots"), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix("-before-v\(SchemaMigrator.currentVersion).sqlite") }
        XCTAssertEqual(snapshots.count, 1)
        let old = try SQLiteConnection(url: try XCTUnwrap(snapshots.first), readOnly: true)
        XCTAssertEqual(try old.query("PRAGMA user_version").first?.integer("user_version"), 7); try old.close()
        try await store.close()
    }

    func testRealImportIsCommittedBeforeAsyncEnrichmentAndRepeatIsIdempotent() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.inatRow(); row["scientific_name"] = "Sciurus carolinensis"; row["taxon_id"] = "46017"
        let account = try await f.store.createSourceAccount(SourceAccountFields(personID: f.helen, source: .inaturalist, username: "inat_test_fixture"))
        let file = try ObservationCSVImporter.parse(CSVFixture.inatData([row]))
        let plan = try await f.store.previewObservationImport(file, accountID: account.id, observerIDs: [f.helen])
        _ = try await f.store.importObservations(plan)
        let original = try await f.store.observations()[0]
        XCTAssertNil(original.fields.taxonID)
        var settings = TaxonomySyncSettings(); settings.automaticAfterImport = true
        try await f.store.setTaxonomySyncSettings(settings)
        let transport = TaxonomyTransportStub([TaxonomyHTTPResponse(data: try fixture("inaturalist-46017"))])
        let service = TaxonomySyncService(store: f.store, client: TaxonomyHTTPClient(transport: transport, interval: 0))
        let applied = try await service.afterImport()
        let receipt = try XCTUnwrap(applied)
        XCTAssertEqual(receipt.createdTaxa, 1); XCTAssertEqual(receipt.associatedObservations, 1)
        let linked = try await f.store.observations()[0]
        XCTAssertEqual(linked.id, original.id); XCTAssertEqual(linked.fields.rawPayload, original.fields.rawPayload)
        XCTAssertEqual(linked.fields.originalTaxonID, "46017"); XCTAssertEqual(linked.fields.identificationStatus, .confirmed)
        assertCSVEqual(try await f.store.checklists().count, 0); assertCSVEqual(try await f.store.personalLifeDex(personID: f.helen).total, 0)
        let repeated = try await f.store.previewObservationImport(file, accountID: account.id, observerIDs: [f.helen])
        XCTAssertEqual(repeated.duplicateCount, 1); _ = try await f.store.importObservations(repeated)
        _ = try await service.afterImport(); assertCSVEqual(await transport.count, 1)
        assertCSVEqual(try await f.store.taxa().count, 1)
    }

    /// A new library has no official table, without which no eBird name can be matched: the first import asks for it, and
    /// not when the library is set to stay offline.
    func testFirstEBirdImportAsksForTheOfficialTableUnlessOffline() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        assertCSVEqual(try await f.store.needsEBirdReference(), false)
        let file = try ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo atthis")]))
        _ = try await f.store.importObservations(f.plan(file))
        assertCSVEqual(try await f.store.needsEBirdReference(), true)
        let transport = TaxonomyTransportStub([]), client = TaxonomyHTTPClient(transport: transport, interval: 0, sleep: { _ in })
        var settings = TaxonomySyncSettings(); settings.offlineOnly = true; try await f.store.setTaxonomySyncSettings(settings)
        _ = try await TaxonomySyncService(store: f.store, client: client).afterImport(); assertCSVEqual(await transport.count, 0)
        settings.offlineOnly = false; try await f.store.setTaxonomySyncSettings(settings)
        do { _ = try await TaxonomySyncService(store: f.store, client: client).afterImport(); XCTFail("no network") } catch { }
        assertCSVEqual(await transport.count > 0, true); assertCSVEqual(try await f.store.snapshot().inventory.observations, 1)
        assertCSVEqual(try await f.store.needsEBirdReference(), true)  // asked for again next time
        assertCSVEqual(try await f.store.awaitsNamesAfterImport(), true)
    }

    /// Many species come from eBird's whole list in three requests; ten at a time, a second apart, they took minutes. A few are
    /// asked for by themselves.
    func testManySpeciesAreNamedFromTheWholeListAtOnce() async throws {
        for (count, requests) in [(40, 1 + 3), (3, 1 + 3)] {
            let f = try await CSVImportFixture(); defer { f.temp.remove() }
            @Sendable func name(_ index: Int) -> String { "Avis specta" + String(UnicodeScalar(UInt8(97 + index / 26))) + String(UnicodeScalar(UInt8(97 + index % 26))) }
            let folder = f.root.appendingPathComponent("ImportLogs/TaxonomyReferences/ebird-2026-test", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = Data((TaxonomyMatchingTests.header + (0..<count).map { "\($0 + 1),species,test\($0),avibase-test-\($0),Test Bird \($0),\(name($0)),Passeriformes,Testidae,Tests,\n" }.joined()).utf8)
            try data.write(to: folder.appendingPathComponent("reference.csv"))
            try JSONEncoder().encode(TaxonomyReferenceManifest(version: "2026", sha256: ImportCanonical.hash(data), sourceURL: URL(string: "https://example.invalid/TEST-taxonomy.csv")!,
                citation: "Explicit synthetic test fixture")).write(to: folder.appendingPathComponent("manifest.json"))
            _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data((0..<count).map { index in
                var row = CSVFixture.row(name: name(index)); row["Taxonomic Order"] = "\(index + 1)"; row["Common Name"] = "Test Bird \(index)"; return row
            }))))
            var settings = TaxonomySyncSettings(); settings.automaticAfterImport = true; try await f.store.setTaxonomySyncSettings(settings)
            // Imported, and quit before a name was matched: the next opening goes on.
            assertCSVEqual(try await f.store.awaitsNamesAfterImport(), true)
            let transport = EBirdListStub(count: count, name: name)
            let receipt = try await TaxonomySyncService(store: f.store, client: TaxonomyHTTPClient(transport: transport, interval: 0)).afterImport()
            assertCSVEqual(try await f.store.awaitsNamesAfterImport(), false)
            XCTAssertEqual(receipt?.createdTaxa, count); assertCSVEqual(try await f.store.taxa(limit: 100).filter { $0.fields.chineseName?.hasPrefix("试鸟") == true }.count, count)
            let asked = await transport.asked
            XCTAssertEqual(asked.count, requests); XCTAssertEqual(asked.filter { $0.contains("cat=species") }.count, count > 30 ? 3 : 0)
            try await f.store.close()
        }
    }

    func testOfflineFailureNeverRollsBackImportedObservation() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.inatRow(); row["scientific_name"] = "Sciurus carolinensis"; row["taxon_id"] = "46017"
        let account = try await f.store.createSourceAccount(SourceAccountFields(personID: f.helen, source: .inaturalist, username: "inat_test_fixture"))
        let file = try ObservationCSVImporter.parse(CSVFixture.inatData([row]))
        _ = try await f.store.importObservations(f.store.previewObservationImport(file, accountID: account.id, observerIDs: [f.helen]))
        let before = try await f.store.observations()
        var settings = TaxonomySyncSettings(); settings.automaticAfterImport = true; try await f.store.setTaxonomySyncSettings(settings)
        let transport = TaxonomyTransportStub([]), client = TaxonomyHTTPClient(transport: transport, interval: 0, sleep: { _ in })
        let preview = try await TaxonomySyncService(store: f.store, client: client).check()
        XCTAssertEqual(preview.applicableCount, 0); XCTAssertFalse(preview.warnings.isEmpty)
        assertCSVEqual(try await f.store.observations(), before); assertCSVEqual(try await f.store.taxa().count, 0)
        let attempts = await transport.count
        _ = try await TaxonomySyncService(store: f.store, client: client).check()
        assertCSVEqual(await transport.count, attempts)
        let service = TaxonomySyncService(store: f.store, client: client)
        _ = try await service.afterImport()
        assertCSVEqual(await service.lastWarnings.isEmpty, false)
    }

    func testBirdReferenceLineageUpdatesAndConceptChangesStaySeparate() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.row(name: "Alcedo atthis"); row["Taxonomic Order"] = "1"
        let file = try ObservationCSVImporter.parse(CSVFixture.data([row])); _ = try await f.store.importObservations(f.plan(file))
        let reference = try TaxonomyMatchingTests.reference()
        let initial = try await f.store.previewEBirdTaxonomy(reference); _ = try await f.store.applyEBirdTaxonomy(planID: initial.id)
        let id = try await f.store.taxa()[0].id, original = try await f.store.observations()
        func update(_ version: String, family: String, concept: String) async throws -> TaxonomySyncPreview {
            let text = TaxonomyMatchingTests.header + TaxonomyMatchingTests.species.replacingOccurrences(of: "Alcedinidae", with: family).replacingOccurrences(of: "avibase-test-one", with: concept)
            let data = Data(text.utf8)
            let manifest = TaxonomyReferenceManifest(version: version, sha256: ImportCanonical.hash(data), sourceURL: URL(string: "https://www.birds.cornell.edu/clementschecklist/TEST-v" + version + ".csv")!, citation: "Explicit controlled test reference, not downloaded data")
            return try await f.store.previewEBirdReferenceUpdate(csv: data, manifest: manifest)
        }
        let lineage = try await update("2026", family: "NewFamily", concept: "avibase-test-one")
        XCTAssertEqual(lineage.rows.first?.kind, .lineage); XCTAssertEqual(lineage.applicableCount, 1)
        _ = try await f.store.applyTaxonomySync(lineage)
        assertCSVEqual(try await f.store.taxa()[0].id, id); assertCSVEqual(try await f.store.taxa()[0].fields.lineage.family, "NewFamily")
        let changed = try await update("2027", family: "NewFamily", concept: "avibase-test-split")
        XCTAssertEqual(changed.rows.first?.kind, .identityConflict); XCTAssertEqual(changed.applicableCount, 0); XCTAssertTrue(changed.rows.first?.freezesIdentity == true)
        _ = try await f.store.applyTaxonomySync(changed)
        assertCSVEqual(try await f.store.observations(), original); assertCSVEqual(try await f.store.taxa()[0].id, id)
        assertCSVEqual(try await f.store.personalLifeDex(personID: f.helen).total, 0)
    }

    /// eBird splits a species and the old code becomes a slash, while a new code keeps the name: the species waits for
    /// review until an export numbered in the new release names the narrower species for every record.
    func testASplitIsSettledOnceEveryRecordNamesTheSpeciesThatKeptTheName() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.row(name: "Alcedo atthis"); row["Taxonomic Order"] = "1"
        let oldFile = try ObservationCSVImporter.parse(CSVFixture.data([row]))
        _ = try await f.store.importObservations(f.plan(oldFile))
        let initial = try await f.store.previewEBirdTaxonomy(TaxonomyMatchingTests.reference()); _ = try await f.store.applyEBirdTaxonomy(planID: initial.id)
        let id = try await f.store.taxa()[0].id
        let text = TaxonomyMatchingTests.header
            + "5,slash,comkin1,avibase-test-one,Common/Blue-eared Kingfisher,Alcedo atthis/meninting,Coraciiformes,Alcedinidae,Kingfishers,\n"
            + "6,species,comkin2,avibase-test-narrow,Common Kingfisher,Alcedo atthis,Coraciiformes,Alcedinidae,Kingfishers,\n"
        let data = Data(text.utf8)
        let manifest = TaxonomyReferenceManifest(version: "2026", sha256: ImportCanonical.hash(data), sourceURL: URL(string: "https://www.birds.cornell.edu/clementschecklist/TEST-v2026.csv")!, citation: "Explicit controlled test reference, not downloaded data")
        let split = try await f.store.previewEBirdReferenceUpdate(csv: data, manifest: manifest)
        XCTAssertEqual(split.rows.first?.kind, .nonSpecies); XCTAssertTrue(split.rows.first?.freezesIdentity == true)
        _ = try await f.store.applyTaxonomySync(split)
        var pending = try await f.store.taxonomyPendingReviewDetails()
        XCTAssertEqual(pending.count, 1)
        // The same records numbered in the old release could be either species: nothing is decided.
        _ = try await f.store.importObservations(f.plan(oldFile, policy: .updateSource))
        pending = try await f.store.taxonomyPendingReviewDetails()
        XCTAssertEqual(pending.count, 1)
        // The newer export names the narrower species: the species is bound to it and keeps its identity.
        row["Taxonomic Order"] = "6"; row["Common Name"] = "[TEST FIXTURE] 新名"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row])), policy: .updateSource))
        pending = try await f.store.taxonomyPendingReviewDetails()
        XCTAssertTrue(pending.isEmpty)
        let taxa = try await f.store.taxa()
        XCTAssertEqual(taxa.map(\.id), [id])
        let targets = try await f.store.taxonomySyncTargets().filter { $0.taxonID == id && $0.provider == .ebird }
        XCTAssertEqual(targets.map(\.externalID), ["comkin2"])
        let observations = try await f.store.observations()
        XCTAssertEqual(observations.map(\.fields.taxonID), [id])
    }

    func testFailedV8MigrationPreservesV7AndItsBackup() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let layout = LibraryLayout(root: temp.url), manifest = try layout.prepare()
        let db = try SQLiteConnection(url: layout.database); try SchemaMigrator.migrate(db, through: 7); try ConfigurationRepository.seedFamily(db, manifest: manifest)
        try db.execute("CREATE TABLE taxonomy_documents(sentinel TEXT)"); try db.execute("INSERT INTO taxonomy_documents VALUES ('keep')"); try db.close()
        do { _ = try await LibraryStore.openWithFamily(root: temp.url); XCTFail("Conflicting schema") } catch { }
        let check = try SQLiteConnection(url: layout.database)
        XCTAssertEqual(try check.query("PRAGMA user_version")[0].integer("user_version"), 7)
        XCTAssertEqual(try check.query("SELECT sentinel FROM taxonomy_documents")[0].string("sentinel"), "keep")
        XCTAssertTrue(try check.query("SELECT name FROM sqlite_master WHERE name='taxonomy_bindings'").isEmpty); try check.close()
    }

    func testVerifiedBirdConceptRenameRetainsUUIDAndScientificNameHistory() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        func reference(_ name: String, version: String) throws -> (Data, TaxonomyReferenceManifest) {
            let csv = Data((TaxonomyMatchingTests.header + "1,species,bkhgul,controlled-stable-concept,Black-headed Gull," + name + ",Charadriiformes,Laridae,Gulls,\n").utf8)
            return (csv, TaxonomyReferenceManifest(version: version, sha256: ImportCanonical.hash(csv), sourceURL: URL(string: "https://www.birds.cornell.edu/clementschecklist/TEST-v" + version + ".csv")!, citation: "Controlled version transition, not an assertion about release history"))
        }
        var row = CSVFixture.row(name: "Larus ridibundus"); row["Taxonomic Order"] = "1"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row]))))
        let (oldCSV, oldManifest) = try reference("Larus ridibundus", version: "2024")
        let initial = try await f.store.previewEBirdTaxonomy(EBirdTaxonomyReference(csv: oldCSV, manifest: oldManifest))
        _ = try await f.store.applyEBirdTaxonomy(planID: initial.id)
        let original = try await f.store.taxa()[0], observations = try await f.store.observations()
        let (newCSV, newManifest) = try reference("Chroicocephalus ridibundus", version: "2025")
        let update = try await f.store.previewEBirdReferenceUpdate(csv: newCSV, manifest: newManifest)
        XCTAssertEqual(update.applicableCount, 1); XCTAssertEqual(update.rows.first?.after?.scientificName, "Chroicocephalus ridibundus")
        _ = try await f.store.applyTaxonomySync(update)
        assertCSVEqual(try await f.store.taxa()[0].id, original.id)
        let names = try await f.store.speciesDetail(taxonID: original.id).names
        XCTAssertTrue(names.contains { $0.fields.name == "Larus ridibundus" && $0.fields.kind == .scientific })
        assertCSVEqual(try await f.store.observations(), observations)
    }

    /// New species in an import are classified unless the person turned it off; turning it off is kept.
    func testAutomaticClassificationAfterImportIsOnUntilTurnedOff() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        assertCSVEqual(try await f.store.taxonomySyncSettings().automaticAfterImport, true)
        var off = TaxonomySyncSettings(); off.automaticAfterImport = false; try await f.store.setTaxonomySyncSettings(off)
        assertCSVEqual(try await f.store.taxonomySyncSettings().automaticAfterImport, false)
        try await f.store.close()
    }

    func testFirstPlatformImportReusesApprovedOfflineBindingWithoutNetworkOptIn() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let record = try squirrel()
        var fields = TaxonFields(scientificName: record.scientificName); fields.status = .accepted; fields.lineage = record.lineage
        let local = try await f.store.createTaxon(fields)
        let scientific = try await f.store.previewTaxonomySync([TaxonomySyncCandidate(target: target(record, taxonID: local.id), record: record)])
        _ = try await f.store.applyTaxonomySync(scientific)
        assertCSVEqual(try await f.store.taxonomySyncSettings(), TaxonomySyncSettings())
        var offline = TaxonomySyncSettings(); offline.automaticAfterImport = false; try await f.store.setTaxonomySyncSettings(offline)
        let account = try await f.store.createSourceAccount(SourceAccountFields(personID: f.helen, source: .inaturalist, username: "inat_test_fixture"))
        var row = CSVFixture.inatRow(); row["scientific_name"] = record.scientificName; row["taxon_id"] = record.externalID
        let file = try ObservationCSVImporter.parse(CSVFixture.inatData([row]))
        let preview = try await f.store.previewObservationImport(file, accountID: account.id, observerIDs: [f.helen])
        XCTAssertEqual(preview.rows[0].taxonID, local.id)
        assertCSVEqual(try await f.store.taxonMappings().count, 0)
        _ = try await f.store.importObservations(preview)
        let observation = try await f.store.observations()[0]
        XCTAssertEqual(observation.fields.taxonID, local.id); XCTAssertEqual(observation.fields.originalTaxonID, record.externalID)
        assertCSVEqual(try await f.store.taxonMappings().count, 1); assertCSVEqual(try await f.store.personalLifeDex(personID: f.helen).total, 0)
    }

    /// The version eBird marks as latest is read from its list, whatever order or month it came in.
    func testTheLatestEBirdVersionIsTheOneTheListMarks() throws {
        let data = Data(#"[{"authorityVer":2025,"latest":false},{"authorityVer":2026,"latest":true},{"authorityVer":2024,"latest":false}]"#.utf8)
        XCTAssertEqual(try TaxonomySyncService.latestEBirdVersion(in: data), "2026")
        XCTAssertThrowsError(try TaxonomySyncService.latestEBirdVersion(in: Data(#"[{"authorityVer":2026}]"#.utf8)))
    }
}
