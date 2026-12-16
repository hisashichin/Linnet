import Foundation
import XCTest
@testable import NatureAtlasCore

final class CoreMigrationTests: XCTestCase, @unchecked Sendable {
    func testV1LibraryUpgradePreservesConfigurationAndFiles() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let layout = LibraryLayout(root: temporary.url)
        let manifest = try layout.prepare()
        let old = try SQLiteConnection(url: layout.database)
        try SchemaMigrator.migrate(old, through: 1)
        try ConfigurationRepository.seedFamily(old, manifest: manifest)
        try old.execute("UPDATE persons SET display_name = '用户修改的名称', revision = 7 WHERE photographer_code = 'HC'")
        let people = try ConfigurationRepository.people(old)
        let cameras = try ConfigurationRepository.cameras(old)
        let sentinel = layout.photos.appendingPathComponent("existing-original.jpg")
        let original = Data("TEST FIXTURE: pre-existing file, not a real JPEG".utf8)
        try original.write(to: sentinel)
        try old.close()

        let upgraded = try await LibraryStore.openWithFamily(root: temporary.url, mode: .existing)
        let snapshot = try await upgraded.snapshot()
        XCTAssertEqual(snapshot.schemaVersion, SchemaMigrator.currentVersion)
        XCTAssertEqual(snapshot.people, people)
        XCTAssertEqual(snapshot.cameras, cameras)
        XCTAssertEqual(snapshot.manifest.libraryID, manifest.libraryID)
        XCTAssertEqual(snapshot.inventory.observations, 0)
        XCTAssertEqual(snapshot.inventory.photoRecords, 0)
        XCTAssertEqual(try Data(contentsOf: sentinel), original)
        let health = try await upgraded.checkHealth()
        XCTAssertTrue(health.isHealthy)
        try await upgraded.close()
    }

    func testFailedV2MigrationRollsBackEveryNewTableAndVersion() throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let database = try SQLiteConnection(url: temporary.url.appendingPathComponent("test.sqlite"))
        let manifest = LibraryManifest()
        try SchemaMigrator.migrate(database, through: 1)
        try ConfigurationRepository.seedFamily(database, manifest: manifest)
        try database.execute("CREATE TABLE observations (sentinel TEXT)")
        try database.execute("INSERT INTO observations VALUES ('preserve this fixture')")
        XCTAssertThrowsError(try SchemaMigrator.migrate(database))
        XCTAssertEqual(try database.query("PRAGMA user_version").first?.integer("user_version"), 1)
        XCTAssertEqual(try database.query("SELECT version FROM schema_migrations").count, 1)
        XCTAssertTrue(try database.query("SELECT name FROM sqlite_master WHERE name IN ('source_accounts','taxa','locations','photos')").isEmpty)
        XCTAssertEqual(try database.query("SELECT sentinel FROM observations").first?.string("sentinel"), "preserve this fixture")
        XCTAssertEqual(try ConfigurationRepository.people(database).count, 2)
        try database.close()
    }

    func testTextBindingPreservesEmbeddedNullAndUnicode() throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let database = try SQLiteConnection(url: temporary.url.appendingPathComponent("test.sqlite"))
        try database.execute("CREATE TABLE notes (body TEXT)")
        let original = "中文\0カワセミ 🐦 after null"
        try database.execute("INSERT INTO notes VALUES (?)", [.text(original)])
        XCTAssertEqual(try database.query("SELECT body FROM notes").first?.string("body"), original)
        try database.close()
    }
}
