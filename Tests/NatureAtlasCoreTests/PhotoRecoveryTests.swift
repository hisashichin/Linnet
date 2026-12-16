import Foundation
import XCTest
@testable import NatureAtlasCore

final class PhotoRecoveryTests: XCTestCase, @unchecked Sendable {
    func testRecoveryAtEachCommitBoundaryIsIdempotent() async throws {
        for fault in [ImportFault.afterIntent, .afterStage, .afterPublish, .afterCommit] {
            let temp = try TemporaryDirectory(); defer { temp.remove() }
            let root = temp.url.appendingPathComponent("Library")
            let sourceURL = temp.url.appendingPathComponent("Source/bird.jpg"); try JPEGFixture.write(sourceURL)
            let original = try Data(contentsOf: sourceURL)
            let store = try await LibraryStore.openWithFamily(root: root)
            var input = JPEGImportDraft(source: try JPEGInspector.inspect(sourceURL))
            input.photographerID = try await store.snapshot().people[0].id
            do { _ = try await store.runJPEGImport([input], fault: fault); XCTFail("Expected simulated interruption") }
            catch is SimulatedImportCrash { }
            try await store.close()
            let reopened = try await LibraryStore.openWithFamily(root: root)
            let interrupted = try await reopened.photoImportBatches(); XCTAssertTrue(interrupted[0].needsRecovery)
            _ = try await reopened.recoverPhotoImports()
            let count = try await reopened.readyPhotos().count
            XCTAssertEqual(count, fault == .afterIntent ? 0 : 1)
            let repeated = try await reopened.recoverPhotoImports(); XCTAssertEqual(repeated, 0)
            let after = try await reopened.readyPhotos().count; XCTAssertEqual(after, count)
            XCTAssertEqual(try Data(contentsOf: sourceURL), original)
            let health = try await reopened.checkHealth(); XCTAssertTrue(health.isHealthy)
            try await reopened.close()
        }
    }

    func testRecoveryDoesNotAdoptUnrelatedFileEvenWhenBytesMatch() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let root = temp.url.appendingPathComponent("Library")
        let sourceURL = temp.url.appendingPathComponent("Source/bird.jpg"); try JPEGFixture.write(sourceURL)
        let store = try await LibraryStore.openWithFamily(root: root)
        var input = JPEGImportDraft(source: try JPEGInspector.inspect(sourceURL)); input.photographerID = try await store.snapshot().people[0].id
        let preview = try await store.previewJPEGImport([input])
        do { _ = try await store.runJPEGImport([input], fault: .afterStage); XCTFail("Expected crash") } catch is SimulatedImportCrash { }
        let destination = root.appendingPathComponent(preview[0].fields!.relativePath)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: sourceURL).write(to: destination)
        let before = try Data(contentsOf: destination)
        let recovered = try await store.recoverPhotoImports(); XCTAssertEqual(recovered, 0)
        let photos = try await store.readyPhotos(); XCTAssertTrue(photos.isEmpty)
        XCTAssertEqual(try Data(contentsOf: destination), before)
        let batches = try await store.photoImportBatches(); XCTAssertEqual(batches[0].status, "needs_review")
        try await store.close()
    }

    func testV2MigrationPreservesPhotoMetadataAndAddsJournalAtomically() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let layout = LibraryLayout(root: temp.url); let manifest = try layout.prepare()
        let db = try SQLiteConnection(url: layout.database)
        try SchemaMigrator.migrate(db, through: 2); try ConfigurationRepository.seedFamily(db, manifest: manifest)
        let people = try ConfigurationRepository.people(db)
        var fields = PhotoFields(originalFilename: "TEST.jpg", storedFilename: "TEST.jpg", relativePath: "Photos/TEST.jpg", sha256: String(repeating: "a", count: 64))
        fields.photographerPersonID = people[0].id
        let before = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID)
        try SchemaMigrator.migrate(db)
        XCTAssertEqual(try ArchiveRepository.record(PhotoFields.self, id: before.id, in: db), before)
        XCTAssertEqual(try db.query("PRAGMA user_version").first?.integer("user_version"), Int64(SchemaMigrator.currentVersion))
        XCTAssertTrue(try db.query("SELECT * FROM photo_import_batches").isEmpty)
        try db.close()
    }

    func testFailedV3MigrationRollsBackAndImportLockExcludesOtherWriters() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let layout = LibraryLayout(root: temp.url); _ = try layout.prepare()
        let db = try SQLiteConnection(url: layout.database)
        try SchemaMigrator.migrate(db, through: 2)
        try db.execute("CREATE TABLE photo_import_items (sentinel TEXT)")
        try db.execute("INSERT INTO photo_import_items VALUES ('TEST FIXTURE preserve')")
        XCTAssertThrowsError(try SchemaMigrator.migrate(db))
        XCTAssertEqual(try db.query("PRAGMA user_version").first?.integer("user_version"), 2)
        XCTAssertTrue(try db.query("SELECT name FROM sqlite_master WHERE name='photo_import_batches'").isEmpty)
        XCTAssertEqual(try db.query("SELECT sentinel FROM photo_import_items").first?.string("sentinel"), "TEST FIXTURE preserve")
        try db.close()
        let files = ManagedPhotoFiles(root: temp.url)
        let lock = try files.acquireImportLock(); defer { Darwin.close(lock) }
        XCTAssertThrowsError(try files.acquireImportLock()) { XCTAssertEqual($0 as? PhotoImportError, .busy) }
    }

    func testRecoveryOfInterruptedDuplicateBatchDoesNotRequireNewIdentity() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let url = temp.url.appendingPathComponent("Source/fixture.jpg"); try JPEGFixture.write(url)
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        var input = JPEGImportDraft(source: try JPEGInspector.inspect(url)); input.photographerID = try await store.snapshot().people[0].id
        _ = try await store.importJPEGs([input])
        let before = try await store.readyPhotos()
        input.photographerID = nil
        do { _ = try await store.runJPEGImport([input], fault: .afterIntent); XCTFail("Expected interruption") } catch is SimulatedImportCrash { }
        _ = try await store.recoverPhotoImports()
        let batches = try await store.photoImportBatches()
        XCTAssertEqual(batches[0].duplicateCount, 1); XCTAssertFalse(batches[0].needsRecovery)
        let after = try await store.readyPhotos(); XCTAssertEqual(after, before)
        try await store.close()
    }
}
