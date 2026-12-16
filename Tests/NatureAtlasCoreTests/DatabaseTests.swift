import Foundation
import XCTest
@testable import NatureAtlasCore

final class DatabaseTests: XCTestCase {
    func testMigrationIsRepeatableAndEnablesForeignKeys() throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let database = try SQLiteConnection(url: temporary.url.appendingPathComponent("test.sqlite"))
        try SchemaMigrator.migrate(database)
        try SchemaMigrator.migrate(database)
        XCTAssertEqual(try database.query("PRAGMA user_version").first?.integer("user_version"), Int64(SchemaMigrator.currentVersion))
        XCTAssertEqual(try database.query("PRAGMA foreign_keys").first?.integer("foreign_keys"), 1)
        XCTAssertEqual(try database.query("SELECT * FROM schema_migrations").count, SchemaMigrator.currentVersion)
        try database.close()
    }

    func testTransactionRollsBackDataAndDDL() throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let database = try SQLiteConnection(url: temporary.url.appendingPathComponent("test.sqlite"))
        try database.execute("CREATE TABLE sample (value TEXT NOT NULL)")
        enum IntentionalFailure: Error { case stop }
        XCTAssertThrowsError(try database.transaction {
            try database.execute("INSERT INTO sample (value) VALUES (?)", [.text("测试 / カワセミ / Kingfisher")])
            try database.execute("CREATE TABLE should_not_survive (id TEXT)")
            throw IntentionalFailure.stop
        })
        XCTAssertTrue(try database.query("SELECT * FROM sample").isEmpty)
        XCTAssertTrue(try database.query("SELECT name FROM sqlite_master WHERE name = 'should_not_survive'").isEmpty)
        try database.transaction {
            try database.execute("INSERT INTO sample (value) VALUES (?)", [.text("' ; DROP TABLE sample; -- 中文")])
        }
        XCTAssertEqual(try database.query("SELECT value FROM sample").first?.string("value"), "' ; DROP TABLE sample; -- 中文")
        try database.close()
    }

    func testNewerDatabaseIsRejectedWithoutChangingVersion() throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let database = try SQLiteConnection(url: temporary.url.appendingPathComponent("test.sqlite"))
        try database.execute("PRAGMA user_version = 99")
        XCTAssertThrowsError(try SchemaMigrator.migrate(database)) { error in
            guard case LibraryError.unsupportedSchemaVersion(99) = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertEqual(try database.query("PRAGMA user_version").first?.integer("user_version"), 99)
        XCTAssertTrue(try database.query("SELECT name FROM sqlite_master WHERE type = 'table'").isEmpty)
        try database.close()
    }

    func testInconsistentMigrationHistoryIsRejected() throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let database = try SQLiteConnection(url: temporary.url.appendingPathComponent("test.sqlite"))
        try SchemaMigrator.migrate(database)
        try database.execute("DELETE FROM schema_migrations")
        XCTAssertThrowsError(try SchemaMigrator.migrate(database))
        try database.close()
    }

    func testForeignKeyAndUniqueCodesAreEnforced() throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let manifest = LibraryManifest()
        let database = try SQLiteConnection(url: temporary.url.appendingPathComponent("test.sqlite"))
        try SchemaMigrator.migrate(database)
        try ConfigurationRepository.seedFamily(database, manifest: manifest)
        XCTAssertThrowsError(try database.execute("""
            UPDATE camera_aliases SET camera_device_id = '99999999-9999-4999-8999-999999999999'
            """))
        XCTAssertThrowsError(try database.execute("UPDATE persons SET photographer_code = 'hc' WHERE photographer_code = 'WC'"))
        XCTAssertThrowsError(try database.execute("DELETE FROM camera_devices WHERE code = 'Z8'"))
        XCTAssertEqual(try database.query("SELECT * FROM persons").count, 2)
        XCTAssertTrue(try database.query("PRAGMA foreign_key_check").isEmpty)
        try database.close()
    }

    func testDefaultsDoNotResetExistingConfiguration() throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let manifest = LibraryManifest()
        let database = try SQLiteConnection(url: temporary.url.appendingPathComponent("test.sqlite"))
        try SchemaMigrator.migrate(database)
        try ConfigurationRepository.seedFamily(database, manifest: manifest)
        try database.execute("UPDATE persons SET display_name = ?, is_active = 0, revision = 2 WHERE photographer_code = 'HC'", [.text("测试修改")])
        try ConfigurationRepository.seedFamily(database, manifest: manifest)
        let person = try ConfigurationRepository.people(database).first { $0.photographerCode == "HC" }
        XCTAssertEqual(person?.displayName, "测试修改")
        XCTAssertEqual(person?.isActive, false)
        XCTAssertEqual(person?.metadata.revision, 2)
        XCTAssertEqual(try database.query("SELECT * FROM camera_aliases").count, 4)
        try database.close()
    }
}

struct TemporaryDirectory: Sendable {
    let url: URL

    init() throws {
        url = TestFolder.url.appendingPathComponent("NatureAtlasTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}
