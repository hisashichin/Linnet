import Foundation
import XCTest
@testable import NatureAtlasCore

final class LibraryWorkspaceTests: XCTestCase, @unchecked Sendable {
    func testFailedSwitchKeepsCurrentLibraryAndSuccessfulSwitchClosesOldConnection() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let workspace = LibraryWorkspace()
        let first = try await workspace.activate(root: temporary.url.appendingPathComponent("First"), mode: .create)
        let oldStore = try await workspace.library()
        do {
            _ = try await workspace.activate(root: temporary.url.appendingPathComponent("Missing"), mode: .existing)
            XCTFail("Missing library must fail")
        } catch LibraryError.missingManifest { }
        let current = try await workspace.library().snapshot()
        XCTAssertEqual(current.manifest.libraryID, first.manifest.libraryID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.url.appendingPathComponent("Missing").path))
        let second = try await workspace.activate(root: temporary.url.appendingPathComponent("Second"), mode: .create)
        XCTAssertNotEqual(second.manifest.libraryID, first.manifest.libraryID)
        do { _ = try await oldStore.snapshot(); XCTFail("Previous connection must be closed") }
        catch LibraryError.closed { }
        let reopened = try await workspace.activate(root: first.root, mode: .existing)
        XCTAssertEqual(reopened.manifest.libraryID, first.manifest.libraryID)
        try await workspace.close()
    }

    func testForeignKeyCorruptionRejectsSwitchAndKeepsPreviousLibrary() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let workspace = LibraryWorkspace()
        let first = try await workspace.activate(root: temporary.url.appendingPathComponent("Healthy"), mode: .create)
        let corruptRoot = temporary.url.appendingPathComponent("CorruptFixture")
        let fixture = try await LibraryStore.openWithFamily(root: corruptRoot, mode: .create)
        try await fixture.close()
        let direct = try SQLiteConnection(url: corruptRoot.appendingPathComponent("atlas.sqlite"))
        try direct.execute("PRAGMA foreign_keys = OFF")
        try direct.execute("UPDATE camera_aliases SET camera_device_id = '99999999-9999-4999-8999-999999999999'")
        try direct.close()
        do { _ = try await workspace.activate(root: corruptRoot, mode: .existing); XCTFail("Corrupt library must be rejected") }
        catch LibraryError.integrityCheckFailed { }
        let current = try await workspace.library().snapshot()
        XCTAssertEqual(current.manifest.libraryID, first.manifest.libraryID)
        try await workspace.close()
    }

    func testCreateModeRefusesExistingLibraryOrUnrelatedFiles() async throws {
        let temporary = try TemporaryDirectory()
        defer { temporary.remove() }
        let root = temporary.url.appendingPathComponent("Existing")
        let store = try await LibraryStore.openWithFamily(root: root, mode: .create)
        let before = try await store.snapshot()
        try await store.close()
        do { _ = try await LibraryStore.openWithFamily(root: root, mode: .create); XCTFail("Must not replace existing library") }
        catch LibraryError.libraryAlreadyExists { }
        let unrelated = temporary.url.appendingPathComponent("Unrelated")
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        let file = unrelated.appendingPathComponent("original.jpg")
        try Data("ORIGINAL TEST FIXTURE".utf8).write(to: file)
        do { _ = try await LibraryStore.openWithFamily(root: unrelated, mode: .create); XCTFail("Must not adopt nonempty directory") }
        catch LibraryError.libraryAlreadyExists { }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "ORIGINAL TEST FIXTURE")
        let reopened = try await LibraryStore.openWithFamily(root: root, mode: .existing)
        let after = try await reopened.snapshot()
        XCTAssertEqual(after.manifest.libraryID, before.manifest.libraryID)
        try await reopened.close()
    }
}
