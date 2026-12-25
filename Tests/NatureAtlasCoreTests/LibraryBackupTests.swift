import Darwin
import Foundation
import XCTest
@testable import NatureAtlasCore

final class LibraryBackupTests: XCTestCase, @unchecked Sendable {
    func testLiveWALSnapshotRestoresIdentityRevisionsRelationsAttributionAndAllBytes() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; edit.addObservations = [f.observation.id]
            edit.featured = .set(true); edit.rating = .set(5); try await f.apply(edit, to: [f.h])
            let detail = try await f.store.photoDetail(id: f.h.id), before = try await f.store.snapshot()
            let wal = f.root.appendingPathComponent("atlas.sqlite-wal")
            XCTAssertTrue(FileManager.default.fileExists(atPath: wal.path))
            let backup = f.root.deletingLastPathComponent().appendingPathComponent("Backup")
            let receipt = try await f.store.createBackup(at: backup)
            XCTAssertEqual(receipt.readyPhotos, 3); XCTAssertEqual(receipt.libraryID, before.manifest.libraryID)
            XCTAssertFalse(FileManager.default.fileExists(atPath: backup.appendingPathComponent("atlas.sqlite-wal").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: backup.appendingPathComponent("atlas.sqlite-shm").path))
            let inspected = try LibraryBackup.inspect(at: backup)
            XCTAssertEqual(inspected.catalogSHA256, receipt.catalogSHA256)
            let target = f.root.deletingLastPathComponent().appendingPathComponent("Restored")
            _ = try LibraryBackup.restore(inspected, to: target)
            let restored = try await LibraryStore.openWithFamily(root: target, mode: .existing)
            assertCSVEqual(try await restored.photoDetail(id: f.h.id), detail)
            assertCSVEqual(try await restored.snapshot().manifest.libraryID, before.manifest.libraryID)
            assertCSVEqual(try await restored.snapshot().manifest.originDeviceID, before.manifest.originDeviceID)
            assertCSVEqual(try await restored.observations(), [f.observation])
            let reference = try await restored.photoDetail(id: f.reference.id).photo
            XCTAssertEqual(reference, f.reference)
            let sourceFiles = try SafeLibraryFiles(root: f.root), restoredFiles = try SafeLibraryFiles(root: target)
            for photo in [f.h, f.w, f.reference] {
                XCTAssertEqual(try sourceFiles.digest(photo.fields.relativePath).sha256, try restoredFiles.digest(photo.fields.relativePath).sha256)
                XCTAssertNotEqual(try sourceFiles.inodeKey(photo.fields.relativePath), try restoredFiles.inodeKey(photo.fields.relativePath))
            }
            var restoredEdit = PhotoEdit(); restoredEdit.title = .set("TEST FIXTURE restored annotation")
            _ = try await restored.editPhotos([restored.photoDetail(id: f.h.id).editToken], edit: restoredEdit)
            assertCSVEqual(try await f.store.photoDetail(id: f.h.id), detail)
            assertCSVEqual(try await restored.verifyLibrary().isHealthy, true)
            try await restored.close()
        }
    }

    func testExistingAndNestedTargetsNeverOverwriteAnything() async throws {
        try await withEditingFixture { f in
            let base = f.root.deletingLastPathComponent(), existing = base.appendingPathComponent("Existing")
            try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: false)
            let sentinel = existing.appendingPathComponent("sentinel"); try Data("TEST FIXTURE sentinel".utf8).write(to: sentinel)
            do { _ = try await f.store.createBackup(at: existing); XCTFail() } catch LibraryBackupError.destinationExists { }
            do { _ = try await f.store.createBackup(at: f.root.appendingPathComponent("Nested")); XCTFail() } catch LibraryBackupError.invalid { }
            do { _ = try await f.store.createBackup(at: base); XCTFail() } catch LibraryBackupError.invalid { }
            let inspection = try await f.store.createBackup(at: base.appendingPathComponent("Backup"))
            XCTAssertThrowsError(try LibraryBackup.restore(inspection, to: existing))
            XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "TEST FIXTURE sentinel")
        }
    }

    func testCorruptOrMissingJPEGPreventsPublishingBackupAndReportsWithoutMutatingDatabase() async throws {
        for missing in [false, true] {
            try await withEditingFixture { f in
                let photoURL = f.root.appendingPathComponent(f.h.fields.relativePath)
                if missing { try FileManager.default.removeItem(at: photoURL) }
                else { try Data("TEST FIXTURE corrupt bytes".utf8).write(to: photoURL) }
                let report = try await f.store.verifyLibrary()
                XCTAssertFalse(report.isHealthy); XCTAssertEqual(report.issueCount, 1); XCTAssertEqual(report.issues.first?.photoID, f.h.id)
                assertCSVEqual(try await f.store.photoDetail(id: f.h.id).photo, f.h)
                let target = f.root.deletingLastPathComponent().appendingPathComponent("FailedBackup")
                do { _ = try await f.store.createBackup(at: target); XCTFail() } catch LibraryBackupError.verificationFailed { }
                XCTAssertFalse(FileManager.default.fileExists(atPath: target.path)); try assertNoIncomplete(in: target.deletingLastPathComponent())
            }
        }
    }

    func testTamperedBackupCannotBeInspectedOrRestoredAndDoesNotCreateTarget() async throws {
        try await withEditingFixture { f in
            let target = f.root.deletingLastPathComponent().appendingPathComponent("Restored")
            let receipt = try await f.store.createBackup(at: f.root.deletingLastPathComponent().appendingPathComponent("Backup"))
            let file = receipt.root.appendingPathComponent(f.h.fields.relativePath)
            try Data("TEST FIXTURE altered".utf8).write(to: file)
            // Said as what it is: "files changed meanwhile, try again" would send one round in circles.
            XCTAssertThrowsError(try LibraryBackup.inspect(at: receipt.root)) { guard case LibraryBackupError.damaged = $0 else { return XCTFail("\($0)") } }
            XCTAssertThrowsError(try LibraryBackup.restore(receipt, to: target))
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        }
    }

    func testUnexpectedWALUnlistedPayloadAndTraversalCatalogAreRejected() async throws {
        try await withEditingFixture { f in
            let receipt = try await f.store.createBackup(at: f.root.deletingLastPathComponent().appendingPathComponent("Backup"))
            for path in ["atlas.sqlite-wal", "Photos/unlisted.jpg"] {
                let extra = receipt.root.appendingPathComponent(path); try Data("TEST FIXTURE extra".utf8).write(to: extra)
                XCTAssertThrowsError(try LibraryBackup.inspect(at: receipt.root)); try FileManager.default.removeItem(at: extra)
            }
            let url = receipt.root.appendingPathComponent("backup.json")
            var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
            var entries = json["files"] as! [[String: Any]]; entries[0]["relativePath"] = "../outside"
            json["files"] = entries; try JSONSerialization.data(withJSONObject: json).write(to: url)
            XCTAssertThrowsError(try LibraryBackup.inspect(at: receipt.root))
        }
    }

    func testSymlinkAndFIFOInPayloadAreRejectedWithoutReadingOutside() async throws {
        try await withEditingFixture { f in
            let path = f.root.appendingPathComponent("ImportLogs/TEST_FIXTURE_unsafe")
            let target = f.root.deletingLastPathComponent().appendingPathComponent("Backup")
            try FileManager.default.createSymbolicLink(at: path, withDestinationURL: f.sourceRoot)
            do { _ = try await f.store.createBackup(at: target); XCTFail() } catch LibraryBackupError.unsafePath { }
            try FileManager.default.removeItem(at: path)
            XCTAssertEqual(mkfifo(path.path, 0o600), 0)
            do { _ = try await f.store.createBackup(at: target); XCTFail() } catch LibraryBackupError.unsafePath { }
            try FileManager.default.removeItem(at: path); try assertNoIncomplete(in: target.deletingLastPathComponent())
        }
    }

    func testDiskFullFaultsCleanOnlyOwnedStagingAndLeaveSourceReadable() async throws {
        try await withEditingFixture { f in
            let base = f.root.deletingLastPathComponent(), target = base.appendingPathComponent("Backup")
            let sentinel = base.appendingPathComponent(".unrelated.incomplete-sentinel")
            try FileManager.default.createDirectory(at: sentinel, withIntermediateDirectories: false)
            for fault in [BackupFault.afterSnapshot, .duringCopy] {
                do { _ = try await f.store.runBackup(at: target, fault: fault); XCTFail() } catch let error as POSIXError { XCTAssertEqual(error.code, .ENOSPC) }
                XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
                XCTAssertTrue(FileManager.default.fileExists(atPath: sentinel.path))
                let others = try FileManager.default.contentsOfDirectory(atPath: base.path).filter { $0.contains("incomplete-") && $0 != sentinel.lastPathComponent }
                XCTAssertTrue(others.isEmpty)
                assertCSVEqual(try await f.store.verifyLibrary().isHealthy, true)
            }
        }
    }

    func testCancellationDuringBackupAndRestoreDoesNotPublishPartialDirectory() async throws {
        try await withEditingFixture { f in
            let base = f.root.deletingLastPathComponent(), cancelled = base.appendingPathComponent("Cancelled")
            let task = Task {
                try await f.store.createBackup(at: cancelled) { progress in
                    if progress.stage == "复制资料库文件" { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            do { _ = try await task.value; XCTFail() } catch is CancellationError { }
            XCTAssertFalse(FileManager.default.fileExists(atPath: cancelled.path)); try assertNoIncomplete(in: base)
            let receipt = try await f.store.createBackup(at: base.appendingPathComponent("Backup"))
            let restoreTask = Task.detached {
                try LibraryBackup.restore(receipt, to: cancelled) { progress in
                    if progress.stage == "恢复副本" { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            do { _ = try await restoreTask.value; XCTFail() } catch is CancellationError { }
            XCTAssertFalse(FileManager.default.fileExists(atPath: cancelled.path)); try assertNoIncomplete(in: base)
        }
    }

    func testUnregisteredFilesArePreservedAndReportedSeparately() async throws {
        try await withEditingFixture { f in
            let extra = f.root.appendingPathComponent("Photos/TEST_FIXTURE_unregistered.bin")
            try Data("TEST FIXTURE unregistered".utf8).write(to: extra)
            let report = try await f.store.verifyLibrary(); XCTAssertTrue(report.isHealthy); XCTAssertEqual(report.unregisteredPhotoFiles, 1)
            let receipt = try await f.store.createBackup(at: f.root.deletingLastPathComponent().appendingPathComponent("Backup"))
            XCTAssertEqual(try Data(contentsOf: receipt.root.appendingPathComponent("Photos/TEST_FIXTURE_unregistered.bin")), try Data(contentsOf: extra))
        }
    }

    func testPendingPhotosBeyondPageBoundaryDoNotLoopOrBecomeMissing() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let layout = LibraryLayout(root: temp.url.appendingPathComponent("Library")); let manifest = try layout.prepare()
        let db = try SQLiteConnection(url: layout.database); try SchemaMigrator.migrate(db)
        try ConfigurationRepository.seedFamily(db, manifest: manifest)
        let person = try ConfigurationRepository.people(db)[0]
        try db.transaction {
            for index in 0..<501 {
                var fields = PhotoFields(originalFilename: "TEST_FIXTURE_\(index).jpg", storedFilename: "TEST_FIXTURE_\(index).jpg", relativePath: "Photos/TEST_FIXTURE_\(index).jpg", sha256: String(format: "%064x", index))
                fields.photographerPersonID = person.id; fields.fileState = .pending
                _ = try ArchiveRepository.insert(fields, into: db, origin: manifest.originDeviceID)
            }
        }
        try db.close()
        let store = try await LibraryStore.openWithFamily(root: layout.root, mode: .existing)
        let report = try await store.verifyLibrary()
        XCTAssertTrue(report.isHealthy); XCTAssertEqual(report.pendingPhotos, 501); XCTAssertEqual(report.checkedPhotos, 0)
        let receipt = try await store.createBackup(at: temp.url.appendingPathComponent("Backup"))
        XCTAssertEqual(receipt.readyPhotos, 0); try await store.close()
    }

    func testInterruptedPublishedPhotoKeepsIntraLibraryHardlinkThroughBackupAndRecovery() async throws {
        for flattened in [false, true] { try await checkInterruptedBackup(flattened: flattened) }
    }

    private func checkInterruptedBackup(flattened: Bool) async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let source = temp.url.appendingPathComponent("Source/TEST_FIXTURE.jpg"); try JPEGFixture.write(source)
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(source)); draft.photographerID = try await store.snapshot().people[0].id
        do { _ = try await store.runJPEGImport([draft], fault: .afterPublish); XCTFail() } catch is SimulatedImportCrash { }
        let inspection = try await store.createBackup(at: temp.url.appendingPathComponent("Backup"))
        _ = try LibraryBackup.inspect(at: inspection.root)
        if flattened {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let catalog = try decoder.decode(BackupCatalog.self, from: Data(contentsOf: inspection.root.appendingPathComponent("backup.json")))
            let link = try XCTUnwrap(catalog.files.first { $0.linkedTo != nil })
            let path = inspection.root.appendingPathComponent(link.relativePath)
            try Data(contentsOf: path).write(to: path, options: .atomic)
            let files = try SafeLibraryFiles(root: inspection.root)
            XCTAssertNotEqual(try files.inodeKey(link.relativePath), try files.inodeKey(link.linkedTo!))
            _ = try LibraryBackup.inspect(at: inspection.root)
        }
        let target = temp.url.appendingPathComponent("Restored"); _ = try LibraryBackup.restore(inspection, to: target)
        let restored = try await LibraryStore.openWithFamily(root: target, mode: .existing)
        assertCSVEqual(try await restored.recoverPhotoImports(), 1)
        assertCSVEqual(try await restored.readyPhotos().count, 1)
        assertCSVEqual(try await restored.verifyLibrary().isHealthy, true)
        assertCSVEqual(try await store.readyPhotos().count, 0)
        try await restored.close(); try await store.close()
    }

    func testRecoveryPreservesEditsMadeAfterCommittedInterruption() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let source = temp.url.appendingPathComponent("Source/TEST_FIXTURE.jpg"); try JPEGFixture.write(source)
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(source)); draft.photographerID = try await store.snapshot().people[0].id
        do { _ = try await store.runJPEGImport([draft], fault: .afterCommit); XCTFail() } catch is SimulatedImportCrash { }
        let photo = try await store.readyPhotos()[0]
        var edit = PhotoEdit(); edit.title = .set("TEST FIXTURE edited after commit"); edit.rating = .set(5)
        _ = try await store.editPhotos([store.photoDetail(id: photo.id).editToken], edit: edit)
        let edited = try await store.photoDetail(id: photo.id)
        _ = try await store.recoverPhotoImports()
        assertCSVEqual(try await store.photoDetail(id: photo.id), edited)
        assertCSVEqual(try await store.photoImportBatches()[0].status, "recovered")
        try await store.close()
    }
}

private func assertNoIncomplete(in directory: URL, file: StaticString = #filePath, line: UInt = #line) throws {
    let paths = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    XCTAssertTrue(paths.filter { $0.contains(".incomplete-") }.isEmpty, file: file, line: line)
}
