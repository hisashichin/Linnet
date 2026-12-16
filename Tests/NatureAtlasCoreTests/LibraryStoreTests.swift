import Foundation
import XCTest
@testable import NatureAtlasCore

final class LibraryStoreTests: XCTestCase, @unchecked Sendable {
    /// Nobody's name and no camera are put in a new library; people are named in the setup assistant.
    func testLibraryCreatesRealFilesAndStartsWithNobody() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let root = temporary.url.appendingPathComponent("Library")
        let store = try await LibraryStore.open(root: root)
        let snapshot = try await store.snapshot()
        XCTAssertEqual(snapshot.schemaVersion, SchemaMigrator.currentVersion)
        XCTAssertTrue(snapshot.people.isEmpty); XCTAssertTrue(snapshot.cameras.isEmpty); XCTAssertTrue(snapshot.aliases.isEmpty)
        let person = try await store.savePerson(PersonInput(displayName: "TEST", photographerCode: "t"))
        XCTAssertEqual(person.metadata.originDeviceID, snapshot.manifest.originDeviceID); XCTAssertEqual(person.metadata.revision, 1)
        for name in ["atlas.sqlite", "manifest.json", "Photos", "Thumbnails", "ImportLogs"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path), name)
        }
        let health = try await store.checkHealth()
        XCTAssertTrue(health.isHealthy)
        XCTAssertEqual(health.foreignKeyViolationCount, 0)
        try await store.close()
    }

    func testCloseAndReopenKeepsIDsAndDoesNotDuplicateSeeds() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let first = try await LibraryStore.openWithFamily(root: temporary.url)
        let before = try await first.snapshot()
        try await first.close()
        do {
            _ = try await first.snapshot()
            XCTFail("Closed store must reject access")
        } catch LibraryError.closed { }
        let reopened = try await LibraryStore.openWithFamily(root: temporary.url)
        let after = try await reopened.snapshot()
        XCTAssertEqual(before.people, after.people)
        XCTAssertEqual(before.cameras, after.cameras)
        XCTAssertEqual(before.aliases, after.aliases)
        XCTAssertEqual(before.manifest.libraryID, after.manifest.libraryID)
        XCTAssertEqual(before.manifest.originDeviceID, after.manifest.originDeviceID)
        try await reopened.close()
    }

    func testExplicitSyntheticCameraAliasesAndUnknownIdentity() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let store = try await LibraryStore.openWithFamily(root: temporary.url)
        // Synthetic EXIF strings, not files from actual cameras.
        for (make, model, expected) in [
            (" NIKON CORPORATION ", "NIKON Z8", "Z8"),
            ("nikon corporation", "NIKON Zf", "ZF"),
            ("Apple", "iPhone 18 Pro", "IP18P"),
            ("APPLE", "iPhone 15 Pro", "IP15P")
        ] {
            let camera = try await store.camera(matchingMake: make, model: model)
            XCTAssertEqual(camera?.code, expected)
        }
        let unknown = try await store.camera(matchingMake: "Unknown", model: "DSC_1599")
        let missing = try await store.camera(matchingMake: nil, model: "NIKON Z 8")
        XCTAssertNil(unknown)
        XCTAssertNil(missing)
        try await store.close()
    }

    func testUnrecognizedNonemptyFolderIsPreserved() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let existing = temporary.url.appendingPathComponent("original.jpg")
        let original = Data("Source sentinel, not a real JPEG".utf8)
        try original.write(to: existing)
        do {
            _ = try await LibraryStore.openWithFamily(root: temporary.url)
            XCTFail("Must not adopt an unrelated directory")
        } catch LibraryError.missingManifest { }
        XCTAssertEqual(try Data(contentsOf: existing), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.url.appendingPathComponent("atlas.sqlite").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.url.appendingPathComponent("manifest.json").path))
    }

    func testInvalidManifestIsNotReplaced() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let manifestURL = temporary.url.appendingPathComponent("manifest.json")
        let original = Data("{invalid JSON".utf8)
        try original.write(to: manifestURL)
        do {
            _ = try await LibraryStore.openWithFamily(root: temporary.url)
            XCTFail("Must reject an unreadable manifest")
        } catch is DecodingError { }
        XCTAssertEqual(try Data(contentsOf: manifestURL), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.url.appendingPathComponent("atlas.sqlite").path))
    }

    func testMismatchedManifestAndDatabaseAreRejected() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let store = try await LibraryStore.openWithFamily(root: temporary.url)
        try await store.close()
        let manifestURL = temporary.url.appendingPathComponent("manifest.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        json["libraryID"] = UUID().uuidString
        try JSONSerialization.data(withJSONObject: json).write(to: manifestURL)
        do {
            _ = try await LibraryStore.openWithFamily(root: temporary.url)
            XCTFail("Must reject mismatched identity")
        } catch LibraryError.libraryIdentityMismatch { }
    }

    func testMissingDatabaseIsNotSilentlyRecreated() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let store = try await LibraryStore.openWithFamily(root: temporary.url)
        try await store.close()
        let databaseURL = temporary.url.appendingPathComponent("atlas.sqlite")
        let manifestURL = temporary.url.appendingPathComponent("manifest.json")
        let manifestBefore = try Data(contentsOf: manifestURL)
        try FileManager.default.removeItem(at: databaseURL)
        do {
            _ = try await LibraryStore.openWithFamily(root: temporary.url)
            XCTFail("Must not silently replace a missing database")
        } catch LibraryError.missingDatabase { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: databaseURL.path))
        XCTAssertEqual(try Data(contentsOf: manifestURL), manifestBefore)
    }

    func testSymlinkedPhotoDirectoryIsRejected() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let root = temporary.url.appendingPathComponent("Library")
        let store = try await LibraryStore.openWithFamily(root: root)
        try await store.close()
        let photos = root.appendingPathComponent("Photos")
        let external = temporary.url.appendingPathComponent("External")
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: photos)
        try FileManager.default.createSymbolicLink(at: photos, withDestinationURL: external)
        do {
            _ = try await LibraryStore.openWithFamily(root: root)
            XCTFail("Must reject redirected managed directories")
        } catch LibraryError.unsafeLibraryDirectory { }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: external.path).isEmpty)
    }
}
