import Foundation
import XCTest
@testable import NatureAtlasCore

final class ObservationMigrationTests: XCTestCase {
    func testV3MigrationPreservesUUIDPhotoAndAuditTables() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let layout = LibraryLayout(root: temp.url); let manifest = try layout.prepare()
        let db = try SQLiteConnection(url: layout.database); defer { try? db.close() }
        try SchemaMigrator.migrate(db, through: 3)
        try ConfigurationRepository.seedFamily(db, manifest: manifest)
        let people = try ConfigurationRepository.people(db)
        var photo = PhotoFields(originalFilename: "TEST FIXTURE.jpg", storedFilename: "TEST FIXTURE.jpg", relativePath: "Photos/TEST FIXTURE.jpg", sha256: String(repeating: "a", count: 64))
        photo.photographerPersonID = people[0].id
        let saved = try ArchiveRepository.insert(photo, into: db, origin: manifest.originDeviceID)
        try SchemaMigrator.migrate(db, through: 4)
        XCTAssertEqual(try ArchiveRepository.record(PhotoFields.self, id: saved.id, in: db), saved)
        XCTAssertEqual(try ConfigurationRepository.people(db), people)
        XCTAssertEqual(try db.query("PRAGMA user_version").first?.integer("user_version"), 4)
        XCTAssertTrue(try db.query("SELECT * FROM observation_import_batches").isEmpty)
        XCTAssertTrue(try db.query("SELECT * FROM photo_import_batches").isEmpty)
        XCTAssertTrue(try db.query("PRAGMA foreign_key_check").isEmpty)
    }

    func testFailedV4MigrationRollsBackNewTablesAndVersion() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let db = try SQLiteConnection(url: temp.url.appendingPathComponent("fixture.sqlite")); defer { try? db.close() }
        try SchemaMigrator.migrate(db, through: 3)
        try db.execute("CREATE TABLE observation_import_items(sentinel TEXT)")
        try db.execute("INSERT INTO observation_import_items VALUES ('TEST FIXTURE preserve')")
        XCTAssertThrowsError(try SchemaMigrator.migrate(db))
        XCTAssertEqual(try db.query("PRAGMA user_version").first?.integer("user_version"), 3)
        XCTAssertEqual(try db.query("SELECT * FROM schema_migrations").count, 3)
        XCTAssertTrue(try db.query("SELECT name FROM sqlite_master WHERE name='observation_import_batches'").isEmpty)
        XCTAssertEqual(try db.query("SELECT sentinel FROM observation_import_items").first?.string("sentinel"), "TEST FIXTURE preserve")
    }
}
