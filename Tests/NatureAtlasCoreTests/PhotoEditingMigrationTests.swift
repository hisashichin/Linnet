import Foundation
import XCTest
@testable import NatureAtlasCore

final class PhotoEditingMigrationTests: XCTestCase {
    func testV4UpgradePreservesBusinessRowsMetadataAndPhotoFile() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let layout = LibraryLayout(root: temp.url); let manifest = try layout.prepare()
        let db = try SQLiteConnection(url: layout.database); defer { try? db.close() }
        try SchemaMigrator.migrate(db, through: 4); try ConfigurationRepository.seedFamily(db, manifest: manifest)
        let people = try ConfigurationRepository.people(db)
        let taxon = try ArchiveRepository.insert(TaxonFields(scientificName: "TEST FIXTURE preservation"), into: db, origin: manifest.originDeviceID)
        var fields = PhotoFields(originalFilename: "TEST_FIXTURE.jpg", storedFilename: "TEST_FIXTURE.jpg", relativePath: "Photos/TEST_FIXTURE.jpg", sha256: String(repeating: "a", count: 64))
        fields.photographerPersonID = people[0].id; fields.rating = 4; fields.title = "TEST FIXTURE prior edit"
        let photo = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID)
        let sentinel = Data("TEST FIXTURE existing file bytes".utf8); try sentinel.write(to: layout.root.appendingPathComponent(fields.relativePath))
        try SchemaMigrator.migrate(db, through: 5); try SchemaMigrator.migrate(db, through: 5)
        XCTAssertEqual(try db.query("PRAGMA user_version").first?.integer("user_version"), 5)
        XCTAssertEqual(try ArchiveRepository.record(PhotoFields.self, id: photo.id, in: db), photo)
        XCTAssertEqual(try ArchiveRepository.record(TaxonFields.self, id: taxon.id, in: db), taxon)
        XCTAssertEqual(try ConfigurationRepository.people(db), people); XCTAssertEqual(try Data(contentsOf: layout.root.appendingPathComponent(fields.relativePath)), sentinel)
        XCTAssertTrue(try db.query("PRAGMA foreign_key_check").isEmpty)
    }

    func testFailedV5UpgradeRollsBackIndexesVersionAndTriggerChanges() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let db = try SQLiteConnection(url: temp.url.appendingPathComponent("fixture.sqlite")); defer { try? db.close() }
        try SchemaMigrator.migrate(db, through: 4)
        try db.execute("CREATE TABLE observations_taxon_date_idx(sentinel TEXT)")
        try db.execute("INSERT INTO observations_taxon_date_idx VALUES ('TEST FIXTURE keep')")
        let triggers = try db.query("SELECT sql FROM sqlite_master WHERE type='trigger' ORDER BY name").map { try $0.string("sql") }
        XCTAssertThrowsError(try SchemaMigrator.migrate(db))
        XCTAssertEqual(try db.query("PRAGMA user_version").first?.integer("user_version"), 4)
        XCTAssertEqual(try db.query("SELECT * FROM schema_migrations").count, 4)
        XCTAssertTrue(try db.query("SELECT name FROM sqlite_master WHERE name='photo_taxa_taxon_status_idx'").isEmpty)
        XCTAssertEqual(try db.query("SELECT sql FROM sqlite_master WHERE type='trigger' ORDER BY name").map { try $0.string("sql") }, triggers)
        XCTAssertEqual(try db.query("SELECT sentinel FROM observations_taxon_date_idx").first?.string("sentinel"), "TEST FIXTURE keep")
    }
}
