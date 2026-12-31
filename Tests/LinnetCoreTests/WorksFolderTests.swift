import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import LinnetCore

/// Works kept in the photographer's works folder (成片文件夹): read there, never copied; a full check reads them where
/// they are, a backup holds only the library's own files.
final class WorksFolderTests: XCTestCase {
    private func folderWork(_ store: LibraryStore, person: UUID, path: String, file: URL) async throws -> UUID {
        let digest = try JPEGInspector.digest(file), id = UUID()
        var fields = PhotoFields(originalFilename: file.lastPathComponent, storedFilename: PhotoFolderKey.storedFilename(id),
                                 relativePath: PhotoFolderKey.relativePath(id), sha256: digest.hash)
        fields.folderPath = path; fields.photographerPersonID = person; fields.fileState = .ready; fields.fileSize = digest.size
        try await store.insertForTesting(fields, id: id)
        return id
    }

    /// Its file is looked for in its member's folder: given to another, it would be found nowhere.
    func testAWorkInAMembersFolderStaysThatMembers() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let works = temp.url.appendingPathComponent("成片"), file = works.appendingPathComponent("DSC_1983.jpg")
        try JPEGFixture.write(file, date: "2026:11:18 16:23:24")
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let people = try await store.snapshot().people
        let id = try await folderWork(store, person: people[0].id, path: "DSC_1983.jpg", file: file)
        let token = try await store.photoDetail(id: id).editToken
        var edit = PhotoEdit(); edit.photographerID = .set(people[1].id)
        do { try await store.editPhotos([token], edit: edit); XCTFail("Its file would be lost") } catch PhotoEditingError.invalid { }
        edit.photographerID = .set(people[0].id); edit.rating = .set(4)
        try await store.editPhotos([token], edit: edit)
        let after = try await store.photoDetail(id: id).photo
        XCTAssertEqual(after.fields.photographerPersonID, people[0].id); XCTAssertEqual(after.fields.rating, 4)
        try await store.close()
    }

    func testAWorkInItsFolderIsReadThereCheckedThereAndLeftOutOfBackups() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let library = temp.url.appendingPathComponent("Library"), works = temp.url.appendingPathComponent("成片")
        let file = works.appendingPathComponent("2026/鸟/DSC_1983.jpg")
        try JPEGFixture.write(file, date: "2026:11:18 16:23:24")
        let store = try await LibraryStore.openWithFamily(root: library)
        let person = try await store.snapshot().people[0].id
        let id = try await folderWork(store, person: person, path: "2026/鸟/DSC_1983.jpg", file: file)

        // No folder set on this Mac yet: the work cannot be read, and says why.
        do { _ = try await store.photoImageData(id: id); XCTFail("No folder") } catch let error as WorksFolderError { XCTAssertEqual(error, .folderUnavailable) }
        await store.setWorksFolders([person: works])
        let preview = try await store.photoImageData(id: id, maxPixelSize: 640)
        XCTAssertFalse(preview.isEmpty)
        let opened = try await store.originalPhotoURL(id: id)
        XCTAssertEqual(opened.resolvingSymlinksInPath().path, file.resolvingSymlinksInPath().path)
        // Nothing was copied into the library's works.
        let copied = try FileManager.default.subpathsOfDirectory(atPath: library.appendingPathComponent("Photos").path).filter { $0.hasSuffix(".jpg") }
        XCTAssertEqual(copied, [])

        var check = try await store.verifyLibrary()
        XCTAssertEqual(check.checkedPhotos, 1); XCTAssertEqual(check.issueCount, 0)

        // A backup holds only the library's own files and still verifies; restoring it brings the record back.
        let backup = temp.url.appendingPathComponent("Backup")
        let made = try await store.createBackup(at: backup)
        XCTAssertEqual(made.readyPhotos, 0)
        _ = try LibraryBackup.restore(LibraryBackup.inspect(at: backup), to: temp.url.appendingPathComponent("Restored"))

        // The file moved away outside the app: the full check says it is not in the folder.
        try FileManager.default.moveItem(at: file, to: works.appendingPathComponent("elsewhere.jpg"))
        check = try await store.verifyLibrary()
        XCTAssertEqual(check.checkedPhotos, 0); XCTAssertEqual(check.photoIssues.map(\.kind), [.missing])
        XCTAssertEqual(check.photoIssues.first?.relativePath, "2026/鸟/DSC_1983.jpg")
        do { _ = try await store.photoImageData(id: id, maxPixelSize: 2000); XCTFail("Missing") } catch let error as WorksFolderError { XCTAssertEqual(error, .fileMissing) }
        try await store.close()
    }

    func testAFolderPathThatWouldLeaveTheFolderOrBelongToNoOneIsRefused() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let person = try await store.snapshot().people[0].id
        for path in ["../outside.jpg", "/abs/a.jpg", "a/../../b.jpg", "a.gif", "a.dng", ""] {
            let id = UUID()
            var fields = PhotoFields(originalFilename: "a.jpg", storedFilename: PhotoFolderKey.storedFilename(id), relativePath: PhotoFolderKey.relativePath(id), sha256: String(repeating: "a", count: 64))
            fields.folderPath = path; fields.photographerPersonID = person
            do { try await store.insertForTesting(fields, id: id); XCTFail("Accepted \(path)") } catch { }
        }
        try await store.close()
    }
}

final class WorksFolderScanTests: XCTestCase {
    func testScanAddsMovesReplacesMissesAndAdoptsLibraryCopies() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let library = temp.url.appendingPathComponent("Library"), works = temp.url.appendingPathComponent("成片")
        let store = try await LibraryStore.openWithFamily(root: library)
        let person = try await store.snapshot().people[0].id
        // A work imported the old way: copied into the library.
        let old = temp.url.appendingPathComponent("old/DSC_0001.jpg")
        try JPEGFixture.write(old, color: 10, make: "NIKON CORPORATION", model: "NIKON Z f", date: "2026:11:18 09:00:00")
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(old)); draft.photographerID = person
        _ = try await store.importJPEGs([draft])
        try FileManager.default.createDirectory(at: works, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: old, to: works.appendingPathComponent("DSC_0001.jpg"))
        try JPEGFixture.write(works.appendingPathComponent("2026-11-18/DSC_0002.jpg"), color: 20, make: "NIKON CORPORATION", model: "NIKON Z f", date: "2026:11:18 09:01:00")
        try JPEGFixture.write(works.appendingPathComponent("2026-11-18/DSC_0003.jpg"), color: 30, date: "2026:11:18 09:02:00")
        try Data("not a jpeg".utf8).write(to: works.appendingPathComponent("broken.jpg"))
        try FileManager.default.copyItem(at: works.appendingPathComponent("2026-11-18/DSC_0002.jpg"), to: works.appendingPathComponent("copy of 0002.jpg"))
        try Data().write(to: works.appendingPathComponent(".hidden.jpg"))

        do { _ = try await store.scanWorksFolder(personID: person); XCTFail("No folder") } catch let error as WorksFolderError { XCTAssertEqual(error, .folderUnavailable) }
        await store.setWorksFolders([person: works])
        var scan = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual(scan.added, 2); XCTAssertEqual(scan.adopted, 1); XCTAssertEqual(scan.files, 5)
        XCTAssertEqual(Set(scan.skipped), ["broken.jpg", "copy of 0002.jpg"])
        var photos = try await store.readyPhotos(personID: person)
        XCTAssertEqual(photos.count, 3)
        XCTAssertTrue(photos.allSatisfy { $0.fields.storage == .folder && $0.fields.relativePath.hasPrefix(PhotoFolderKey.prefix) })
        XCTAssertNotNil(photos.first { $0.fields.originalFilename == "DSC_0002.jpg" }?.fields.cameraDeviceID, "camera recognised from EXIF")
        for photo in photos { let data = try await store.photoImageData(id: photo.id, maxPixelSize: 1000); XCTAssertFalse(data.isEmpty) }
        var check = try await store.verifyLibrary()
        XCTAssertEqual(check.checkedPhotos, 3); XCTAssertEqual(check.photoIssues, [])
        XCTAssertEqual(check.unregisteredPhotoFiles, 1, "the old library copy is left for the person to put away")

        // Nothing changed: a second look reads no file and changes nothing.
        scan = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual([scan.added, scan.relinked, scan.adopted, scan.updated, scan.missing], [0, 0, 0, 0, 0])

        // Renamed, exported again at the same place, and deleted outside the app.
        try FileManager.default.moveItem(at: works.appendingPathComponent("2026-11-18/DSC_0002.jpg"), to: works.appendingPathComponent("2026-11-18/白鹡鸰.jpg"))
        try FileManager.default.removeItem(at: works.appendingPathComponent("copy of 0002.jpg"))
        try JPEGFixture.write(works.appendingPathComponent("2026-11-18/DSC_0003.jpg"), color: 200, date: "2026:11:18 09:02:00")
        let id1 = try XCTUnwrap(photos.first { $0.fields.originalFilename == "DSC_0001.jpg" }?.id)
        try FileManager.default.removeItem(at: works.appendingPathComponent("DSC_0001.jpg"))
        scan = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual(scan.relinked, 1); XCTAssertEqual(scan.missing, 1); XCTAssertEqual(scan.added, 0)
        XCTAssertEqual(scan.updated, 1)
        // Exported again it is the same photo, with another content for what is kept of its picture.
        let again = try XCTUnwrap(photos.first { $0.fields.originalFilename == "DSC_0003.jpg" }), key = try await store.photoContentKey(id: again.id)
        XCTAssertEqual(scan.updatedIDs, [again.id]); XCTAssertFalse(again.fields.sha256.hasPrefix(key)); XCTAssertEqual(key.count, 12)
        photos = try await store.readyPhotos(personID: person)
        XCTAssertEqual(Set(photos.map(\.fields.folderPath)), ["2026-11-18/白鹡鸰.jpg", "2026-11-18/DSC_0003.jpg"])
        check = try await store.verifyLibrary()
        XCTAssertEqual(check.photoIssues.map(\.photoID), [id1])

        // DSC_0001 is missing from the folder right now, so the library's copy is not offered (it may be the only one left).
        let leftovers = try await store.leftoverLibraryCopies(); XCTAssertEqual(leftovers, [])
        // Put back: found again.
        try FileManager.default.copyItem(at: old, to: works.appendingPathComponent("DSC_0001.jpg"))
        scan = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual(scan.relinked, 1)
        let back = try await store.readyPhotos(personID: person); XCTAssertEqual(back.count, 3)
        let offered = try await store.leftoverLibraryCopies()
        XCTAssertEqual(offered.map(\.photoID), [id1])
        let bin = temp.url.appendingPathComponent("Trash")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let moved = try await store.trashLeftoverCopies(offered.map(\.relativePath) + ["Photos/not-a-leftover.jpg"]) { url in
            try FileManager.default.moveItem(at: url, to: bin.appendingPathComponent(url.lastPathComponent))
        }
        XCTAssertEqual(moved, 1)
        let leftInLibrary = try FileManager.default.subpathsOfDirectory(atPath: library.appendingPathComponent("Photos").path).filter { $0.hasSuffix(".jpg") }
        XCTAssertEqual(leftInLibrary, [], "the copy and its empty day folders are gone")
        let after = try await store.verifyLibrary(); XCTAssertEqual(after.unregisteredPhotoFiles, 0); XCTAssertEqual(after.checkedPhotos, 3)

        // Dropped photos are copied under 拖入的照片/<day>; content already in is not copied again; then a look adds them.
        let dropped = temp.url.appendingPathComponent("drop")
        try JPEGFixture.write(dropped.appendingPathComponent("new.jpg"), color: 99, date: "2026:12:01 08:00:00")
        try FileManager.default.copyItem(at: old, to: dropped.appendingPathComponent("again.jpg"))
        try Data("x".utf8).write(to: dropped.appendingPathComponent("notes.txt"))
        let day = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-09T03:00:00Z"))
        let copy = try await store.copyIntoWorksFolder([dropped], personID: person, today: day)
        XCTAssertEqual(copy.copied, ["2026-12-01/new.jpg"], "into the folder of the day it was taken"); XCTAssertEqual(copy.alreadyIn, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dropped.appendingPathComponent("new.jpg").path), "the original stays")
        scan = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual(scan.added, 1)
        let waiting = try await store.unidentifiedWorkCount(personID: person, paths: copy.copied), none = try await store.unidentifiedWorkCount(personID: person, paths: ["2026-12-01/other.jpg"])
        XCTAssertEqual(waiting, 1, "of the copied ones"); XCTAssertEqual(none, 0)
        // A photo with no shooting time goes under the day it was dropped; the plan says where before anything is copied.
        try JPEGFixture.write(dropped.appendingPathComponent("undated.jpg"), color: 77)
        let plan = try await store.planWorksFolderCopy([dropped], today: day)
        XCTAssertEqual(plan.folders.map(\.name), ["2026-12-09"]); XCTAssertEqual(plan.alreadyIn, 2); XCTAssertEqual(plan.files.map(\.undated), [true], "that day is not the one it was taken on")
        // Those told of with the originals they came in with are not new in the folder once more.
        let arrivals = try await store.worksArrivals(personIDs: [person]), all = try XCTUnwrap(arrivals.first)
        XCTAssertTrue(all.works.contains { $0.path == copy.copied[0] }); XCTAssertEqual(all.latest, all.works[0].created); XCTAssertEqual(all.without([]), all)
        XCTAssertEqual(all.without([copy.copied[0]])?.works.count ?? 0, all.works.count - 1); XCTAssertNil(all.without(Set(all.works.map(\.path))))
        try await store.close()
    }

    func testAMissingWorkRemovedFromTheLibraryIsNotTakenBackByAScanUntilRestored() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let library = temp.url.appendingPathComponent("Library"), works = temp.url.appendingPathComponent("成片")
        let store = try await LibraryStore.openWithFamily(root: library)
        let person = try await store.snapshot().people[0].id
        let file = works.appendingPathComponent("2026-11-18/DSC_0001.jpg"), kept = temp.url.appendingPathComponent("kept.jpg")
        try JPEGFixture.write(file, color: 40, date: "2026:11:18 09:00:00")
        await store.setWorksFolders([person: works])
        _ = try await store.scanWorksFolder(personID: person)
        let first = try await store.readyPhotos(personID: person).first
        let id = try XCTUnwrap(first?.id)
        do { _ = try await store.removedPhotoThumbnail(id: id); XCTFail("not removed") } catch { XCTAssertEqual(error as? AtlasDataError, .recordNotFound) }

        try FileManager.default.moveItem(at: file, to: kept)
        // The folder now reads empty: held back and asked about first, then marked once the person confirms.
        var scan = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual(scan.missing, 0); XCTAssertEqual(scan.held, [id])
        scan = try await store.scanWorksFolder(personID: person, markingMissing: Set(scan.held))
        XCTAssertEqual(scan.missing, 1)
        var missing = try await store.missingWorks(personIDs: [person]); XCTAssertEqual(missing.map(\.id), [id])

        try await store.removePhotos([try await store.photoDetail(id: id).editToken], reason: "找不到成片文件")
        missing = try await store.missingWorks(personIDs: [person]); XCTAssertEqual(missing, [])
        let removed = try await store.removedPhotos(); XCTAssertEqual(removed.map(\.id), [id])
        let thumbnail = try await store.removedPhotoThumbnail(id: id); XCTAssertFalse(thumbnail.isEmpty, "the kept thumbnail, though the file is gone")

        // The file comes back: a removed work stays removed.
        try FileManager.default.moveItem(at: kept, to: file)
        scan = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual([scan.added, scan.relinked], [0, 0])
        var ready = try await store.readyPhotos(personID: person); XCTAssertEqual(ready, [])

        // Restored from 设置 → 已作废与已移除, the next scan finds its file again.
        try await store.restoreRemovedPhotos([id])
        scan = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual(scan.relinked, 1)
        ready = try await store.readyPhotos(personID: person); XCTAssertEqual(ready.map(\.id), [id])
    }
}

final class WorkFormatTests: XCTestCase {
    /// A picture in one of Lightroom's export formats, with a shooting time, written by ImageIO.
    private func write(_ url: URL, type: String, color: CGFloat) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: color, green: 0.5, blue: 0.3, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:11:20 08:00:00"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
    }

    func testLightroomExportFormatsBecomeWorksButADNGStaysOut() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let works = temp.url.appendingPathComponent("成片")
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let person = try await store.snapshot().people[0].id
        try write(works.appendingPathComponent("a.png"), type: "public.png", color: 0.1)
        try write(works.appendingPathComponent("b.tif"), type: "public.tiff", color: 0.4)
        try write(works.appendingPathComponent("c.heic"), type: "public.heic", color: 0.7)
        try Data("not really a dng".utf8).write(to: works.appendingPathComponent("d.dng"))
        await store.setWorksFolders([person: works])
        let scan = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual(scan.added, 3); XCTAssertEqual(scan.files, 3, "the DNG is not looked at: it is an original")
        let photos = try await store.readyPhotos(personID: person)
        XCTAssertEqual(Set(photos.map(\.fields.originalFilename)), ["a.png", "b.tif", "c.heic"])
        XCTAssertTrue(photos.allSatisfy { $0.fields.captureLocal == "2026-11-20T08:00:00" })
        for photo in photos { let preview = try await store.photoImageData(id: photo.id, maxPixelSize: 1000); XCTAssertFalse(preview.isEmpty) }
        let check = try await store.verifyLibrary(); XCTAssertEqual(check.checkedPhotos, 3); XCTAssertEqual(check.photoIssues, [])
        // A dropped TIFF keeps its own name and kind in the day folder.
        let drop = temp.url.appendingPathComponent("drop/e.tiff")
        try write(drop, type: "public.tiff", color: 0.9)
        let copy = try await store.copyIntoWorksFolder([drop], personID: person)
        XCTAssertEqual(copy.copied, ["2026-11-20/e.tiff"])
        try await store.close()
    }
}

extension LibraryStore {
    func insertForTesting(_ fields: PhotoFields, id: UUID) throws {
        _ = try ArchiveRepository.insert(fields, into: connection(), origin: manifest.originDeviceID, id: id)
    }
}

/// A works folder that loses most of its files at once (a drive not connected, files sent to the cloud, the folder
/// emptied) is asked about before anything is marked not found.
final class WorksFolderHoldTests: XCTestCase {
    /// A works folder holding `count` exports, read once.
    private func scannedFolder(_ count: Int) async throws -> (temp: TemporaryDirectory, store: LibraryStore, person: UUID, works: URL, files: [URL]) {
        let temp = try TemporaryDirectory()
        let works = temp.url.appendingPathComponent("成片")
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let person = try await store.snapshot().people[0].id
        var files: [URL] = []
        for i in 0..<count {
            let file = works.appendingPathComponent(String(format: "2026-11-18/DSC_%04d.jpg", i))
            try JPEGFixture.write(file, color: UInt8(i * 5 % 256), date: String(format: "2026:11:18 09:%02d:%02d", i / 60, i % 60))
            files.append(file)
        }
        await store.setWorksFolders([person: works])
        let first = try await store.scanWorksFolder(personID: person)
        XCTAssertEqual(first.added, count)
        return (temp, store, person, works, files)
    }

    /// Deleting a few exports is everyday work: marked at once. Most of the folder gone at once is held back and asked
    /// about; a later look marks those the person was shown, if still gone.
    func testMostOfTheFolderGoingAtOnceIsHeldUntilConfirmed() async throws {
        let f = try await scannedFolder(30); defer { f.temp.remove() }
        for file in f.files.prefix(5) { try FileManager.default.removeItem(at: file) }
        var scan = try await f.store.scanWorksFolder(personID: f.person)
        XCTAssertEqual(scan.missing, 5); XCTAssertTrue(scan.held.isEmpty)
        // 20 more of the 25 still there: at least 20 and more than half.
        for file in f.files[5..<25] { try FileManager.default.removeItem(at: file) }
        scan = try await f.store.scanWorksFolder(personID: f.person)
        XCTAssertEqual(scan.missing, 0); XCTAssertEqual(scan.held.count, 20)
        assertWorksEqual(try await f.store.missingWorks(personIDs: [f.person]).count, 5, "nothing more marked")
        scan = try await f.store.scanWorksFolder(personID: f.person, markingMissing: Set(scan.held))
        XCTAssertEqual(scan.missing, 20); XCTAssertTrue(scan.held.isEmpty)
        assertWorksEqual(try await f.store.missingWorks(personIDs: [f.person]).count, 25)
    }

    /// A folder that reads empty is held back however small; files iCloud keeps in the cloud are never not found.
    func testAnEmptyFolderIsHeldAndCloudPlaceholdersAreNotMissing() async throws {
        let f = try await scannedFolder(6); defer { f.temp.remove() }
        // iCloud "Optimize Mac Storage": each file becomes a hidden .name.icloud beside where it was.
        for file in f.files { try FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent("." + file.lastPathComponent + ".icloud")) }
        var scan = try await f.store.scanWorksFolder(personID: f.person)
        XCTAssertEqual(scan.inCloud, 6); XCTAssertEqual(scan.missing, 0); XCTAssertTrue(scan.held.isEmpty)
        for file in f.files { try FileManager.default.removeItem(at: file.deletingLastPathComponent().appendingPathComponent("." + file.lastPathComponent + ".icloud")) }
        scan = try await f.store.scanWorksFolder(personID: f.person)
        XCTAssertEqual(scan.missing, 0); XCTAssertEqual(scan.held.count, 6, "nothing left at all: asked even under 20")
    }

    func testTheHoldThreshold() {
        XCTAssertFalse(WorksFolderScanner.holdsMissing(marking: 0, standing: 0, present: 0))
        XCTAssertTrue(WorksFolderScanner.holdsMissing(marking: 3, standing: 3, present: 0))
        XCTAssertTrue(WorksFolderScanner.holdsMissing(marking: 20, standing: 39, present: 19))
        XCTAssertFalse(WorksFolderScanner.holdsMissing(marking: 20, standing: 40, present: 20), "exactly half is not more than half")
        XCTAssertFalse(WorksFolderScanner.holdsMissing(marking: 19, standing: 20, present: 1), "under 20")
        XCTAssertFalse(WorksFolderScanner.holdsMissing(marking: 300, standing: 5000, present: 4700), "a few percent of a large folder")
    }
}

private func assertWorksEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(actual, expected, message, file: file, line: line)
}

/// What a look through a works folder may conclude: only about the folder it read, the part of it that could be read, the
/// works the person was asked about, and the photo a file really is.
final class WorksFolderScopeTests: XCTestCase {
    private struct Fixture { let temp: TemporaryDirectory, store: LibraryStore, person: UUID, works: URL }
    private func fixture() async throws -> Fixture {
        let temp = try TemporaryDirectory(), works = temp.url.appendingPathComponent("成片")
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let person = try await store.snapshot().people[0].id
        await store.setWorksFolders([person: works])
        return Fixture(temp: temp, store: store, person: person, works: works)
    }
    private func ready(_ f: Fixture) async throws -> [String: Photo] {
        Dictionary(uniqueKeysWithValues: try await f.store.readyPhotos(personID: f.person).map { ($0.fields.folderPath!, $0) })
    }
    private func markNonBird(_ f: Fixture, _ id: UUID) async throws {
        var edit = PhotoEdit(); edit.nonBird = .set(true)
        let token = try await f.store.photoDetail(id: id).editToken; _ = try await f.store.editPhotos([token], edit: edit)
    }

    /// Another folder is chosen while the first is still being read: what was read belongs to the first and changes nothing.
    func testALookThatOutlivesItsFolderChangesNothing() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        let other = f.temp.url.appendingPathComponent("另一个")
        try JPEGFixture.write(f.works.appendingPathComponent("first.jpg"), color: 50, date: "2026:04:18 12:00:00")
        try JPEGFixture.write(other.appendingPathComponent("second.jpg"), color: 90, date: "2026:05:01 12:00:00")
        // Held inside the reading of the first folder until the second has been looked through.
        let gate = DispatchSemaphore(value: 0), reading = AsyncStream<Void>.makeStream()
        let store = f.store, person = f.person
        let late = Task { try await store.scanWorksFolder(personID: person) { _ in reading.continuation.yield(()); _ = gate.wait(timeout: .now() + 10) } }
        for await _ in reading.stream { break }
        await f.store.setWorksFolders([f.person: other])
        let second = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(second.added, 1)
        gate.signal(); reading.continuation.finish()
        do { _ = try await late.value; XCTFail("an answer about a folder no longer chosen") } catch { XCTAssertTrue(error is CancellationError) }
        let works = try await ready(f); XCTAssertEqual(Set(works.keys), ["second.jpg"])
        let check = try await f.store.verifyLibrary(); XCTAssertEqual(check.issueCount, 0)
        try await f.store.close()
    }

    /// The same, when the first folder is chosen again before the look ends: it was read before whatever happened since.
    func testALookFromBeforeTheFolderWasChangedAndBackChangesNothing() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        let other = f.temp.url.appendingPathComponent("另一个"); try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try JPEGFixture.write(f.works.appendingPathComponent("a.jpg"), color: 50, date: "2026:04:18 12:00:00"); try JPEGFixture.write(f.works.appendingPathComponent("z.jpg"), color: 90, date: "2026:05:01 12:00:00")
        await f.store.setWorksFolders([f.person: f.works]) // as it stands on disk, now that it exists
        let gate = DispatchSemaphore(value: 0), reading = AsyncStream<Void>.makeStream(), store = f.store, person = f.person
        let late = Task { try await store.scanWorksFolder(personID: person) { if $0.filename == "z.jpg" { reading.continuation.yield(()); _ = gate.wait(timeout: .now() + 10) } } }
        for await _ in reading.stream { break }
        await f.store.setWorksFolders([f.person: other])
        try FileManager.default.moveItem(at: f.works.appendingPathComponent("a.jpg"), to: other.appendingPathComponent("a.jpg"))
        await f.store.setWorksFolders([f.person: f.works]); await f.store.setWorksFolders([f.person: f.works])
        let now = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(now.added, 1)
        gate.signal(); reading.continuation.finish()
        do { _ = try await late.value; XCTFail("what it read is older than the folder's last choosing") } catch { XCTAssertTrue(error is CancellationError) }
        let works = try await ready(f); XCTAssertEqual(Set(works.keys), ["z.jpg"])
        // The same folder told again, as every refresh does, is no change: a look under way goes on.
        let again = Task { try await store.scanWorksFolder(personID: person) }; await f.store.setWorksFolders([f.person: f.works]); _ = try await again.value
        try await f.store.close()
    }

    /// One name holds one photo, then another, then the first again (put back from a copy): each record keeps its own photo
    /// and marks, and a second look has nothing to settle.
    func testTheFirstPhotoPutBackUnderItsNameTakesItFromTheSecond() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        let file = f.works.appendingPathComponent("frame.jpg"), a = f.temp.url.appendingPathComponent("甲.jpg"), b = f.temp.url.appendingPathComponent("乙.jpg")
        try JPEGFixture.write(a, color: 20, make: "Maker", model: "A", date: "2026:11:18 09:00:00"); try JPEGFixture.write(b, color: 210, make: "Maker", model: "B", date: "2026:12:09 16:30:00")
        try FileManager.default.createDirectory(at: f.works, withIntermediateDirectories: true)
        var step = 0.0
        func put(_ source: URL) async throws -> WorksFolderScan {
            step += 1; try? FileManager.default.removeItem(at: file); try FileManager.default.copyItem(at: source, to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_500_000_000 + step)], ofItemAtPath: file.path)
            return try await f.store.scanWorksFolder(personID: f.person)
        }
        func state() async throws -> (ready: [UUID], missing: [UUID]) { try await (f.store.readyPhotos(personID: f.person).map(\.id), f.store.missingWorks(personIDs: [f.person]).map(\.id)) }
        _ = try await put(a); let first = try await state().ready[0]
        _ = try await put(b); let second = try await state().ready[0]; XCTAssertNotEqual(first, second); try await markNonBird(f, second)
        for (source, here, gone) in [(a, first, second), (b, second, first), (a, first, second)] {
            let scan = try await put(source); XCTAssertEqual([scan.added, scan.relinked, scan.updated, scan.missing], [0, 1, 0, 1])
            let now = try await state(); XCTAssertEqual(now.ready, [here]); XCTAssertEqual(now.missing, [gone])
            let again = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([again.added, again.relinked, again.updated, again.missing], [0, 0, 0, 0])
        }
        let marked = try await f.store.photoDetail(id: second), plain = try await f.store.photoDetail(id: first); XCTAssertTrue(marked.isNonBird); XCTAssertFalse(plain.isNonBird)
        // A library left by the fault, both records standing on the one file: the next look settles it by the content.
        do { let db = try SQLiteConnection(url: f.temp.url.appendingPathComponent("Library/atlas.sqlite")); defer { try? db.close() }
             try db.execute("UPDATE photos SET file_state='ready' WHERE id=?", [.text(second.uuidString)]) }
        let healed = try await f.store.scanWorksFolder(personID: f.person), now = try await state(); XCTAssertEqual(healed.missing, 1); XCTAssertEqual(now.ready, [first]); XCTAssertEqual(now.missing, [second])
        try await f.store.close()
    }

    func testALookCalledOffChangesNothing() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        try JPEGFixture.write(f.works.appendingPathComponent("first.jpg"), color: 50, date: "2026:04:18 12:00:00")
        let gate = DispatchSemaphore(value: 0), reading = AsyncStream<Void>.makeStream()
        let store = f.store, person = f.person
        let look = Task { try await store.scanWorksFolder(personID: person) { _ in reading.continuation.yield(()); _ = gate.wait(timeout: .now() + 10) } }
        for await _ in reading.stream { break }
        look.cancel(); gate.signal(); reading.continuation.finish()
        do { _ = try await look.value; XCTFail("called off") } catch { XCTAssertTrue(error is CancellationError) }
        let works = try await ready(f); XCTAssertTrue(works.isEmpty)
        try await f.store.close()
    }

    func testASubfolderThatCannotBeReadIsNotTakenAsEmpty() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        let day = f.works.appendingPathComponent("2026-05-02")
        try JPEGFixture.write(day.appendingPathComponent("one.jpg"), color: 35, date: "2026:05:02 12:00:00")
        try JPEGFixture.write(f.works.appendingPathComponent("two.jpg"), color: 50, date: "2026:05:03 12:00:00")
        try JPEGFixture.write(f.works.appendingPathComponent("three.jpg"), color: 70, date: "2026:05:04 12:00:00")
        var scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(scan.added, 3)
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: day.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: day.path) }
        guard (try? manager.contentsOfDirectory(atPath: day.path)) == nil else { throw XCTSkip("the folder can still be read") }
        scan = try await f.store.scanWorksFolder(personID: f.person)
        XCTAssertEqual(scan.missing, 0); XCTAssertEqual(scan.unread, ["2026-05-02/"])
        // Deleted where it can be read: still said at once.
        try manager.removeItem(at: f.works.appendingPathComponent("two.jpg"))
        scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(scan.missing, 1)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: day.path)
        scan = try await f.store.scanWorksFolder(personID: f.person)
        XCTAssertEqual(scan.relinked, 0); XCTAssertEqual(scan.unread, [])
        let works = try await ready(f); XCTAssertEqual(Set(works.keys), ["2026-05-02/one.jpg", "three.jpg"])
        try await f.store.close()
    }

    /// The person marked the works they were shown; one that went since is asked about on its own, and one that came back is left.
    func testOnlyTheWorksThePersonWasShownAreMarked() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        func file(_ i: Int) -> URL { f.works.appendingPathComponent(String(format: "DSC_%04d.jpg", i)) }
        for i in 0..<30 { try JPEGFixture.write(file(i), color: UInt8(i * 5), date: String(format: "2026:11:18 09:%02d:00", i)) }
        var scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(scan.added, 30)
        let ids = try await ready(f).mapValues(\.id)
        let aside = f.temp.url.appendingPathComponent("aside.jpg"); try FileManager.default.copyItem(at: file(0), to: aside)
        for i in 0..<20 { try FileManager.default.removeItem(at: file(i)) }
        scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(scan.held.count, 20)
        let shown = Set(scan.held)
        try FileManager.default.moveItem(at: aside, to: file(0)); try FileManager.default.removeItem(at: file(25))
        scan = try await f.store.scanWorksFolder(personID: f.person, markingMissing: shown)
        XCTAssertEqual(scan.missing, 19); XCTAssertEqual(scan.held, [ids["DSC_0025.jpg"]!])
        let works = try await ready(f); XCTAssertNotNil(works["DSC_0000.jpg"]); XCTAssertNotNil(works["DSC_0025.jpg"])
        try await f.store.close()
    }

    /// Decided on the originals while the files were away: they have it once they are back, at their place or under another.
    func testAFileThatComesBackHasWhatWasDecidedMeanwhile() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        let away = f.temp.url.appendingPathComponent("away"); try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        for (name, minute, color) in [("DSC_0001", "00", 20), ("DSC_0002", "10", 90), ("DSC_0003", "20", 160)] as [(String, String, UInt8)] {
            try JPEGFixture.write(f.works.appendingPathComponent(name + ".jpg"), color: color, make: "NIKON CORPORATION", model: "NIKON Z f", date: "2026:11:18 09:\(minute):00", subsecond: "54")
        }
        _ = try await f.store.scanWorksFolder(personID: f.person); let ids = try await ready(f).mapValues(\.id)
        for name in ["DSC_0001.jpg", "DSC_0002.jpg"] { try FileManager.default.moveItem(at: f.works.appendingPathComponent(name), to: away.appendingPathComponent(name)) }
        var scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(scan.missing, 2)
        let shots = [("DSC_0001", "00"), ("DSC_0002", "10")].map { OriginalPhoto(path: "A/\($0.0).NEF", fileSize: 10, modified: 1, capturedAt: "2026-11-18T09:\($0.1):00", subsecond: "54", camera: "NIKON Z f") }
        let decided = try await f.store.decideOriginals(shots, personID: f.person, choice: .notBird); XCTAssertEqual(decided.worksUpdated, 0)
        try FileManager.default.moveItem(at: away.appendingPathComponent("DSC_0001.jpg"), to: f.works.appendingPathComponent("DSC_0001.jpg"))
        try FileManager.default.moveItem(at: away.appendingPathComponent("DSC_0002.jpg"), to: f.works.appendingPathComponent("DSC_0002-2.jpg"))
        scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([scan.relinked, scan.added, scan.missing], [2, 0, 0])
        for (name, expected) in [("DSC_0001.jpg", true), ("DSC_0002.jpg", true), ("DSC_0003.jpg", false)] {
            let said = try await f.store.photoDetail(id: ids[name]!).isNonBird; XCTAssertEqual(said, expected, name)
        }
        try await f.store.close()
    }

    /// Exported again after more editing: the same work, with everything said of it.
    func testTheSameShotExportedAgainStaysTheSameWork() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        let file = f.works.appendingPathComponent("DSC_0001.jpg")
        try JPEGFixture.write(file, color: 20, make: "NIKON CORPORATION", model: "NIKON Z f", date: "2026:11:18 09:00:00", subsecond: "54")
        _ = try await f.store.scanWorksFolder(personID: f.person)
        let id = try await ready(f)["DSC_0001.jpg"]!.id; try await markNonBird(f, id)
        try JPEGFixture.write(file, color: 120, make: "NIKON CORPORATION", model: "NIKON Z f", date: "2026:11:18 09:00:00", subsecond: "54")
        var scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([scan.updated, scan.added, scan.missing], [1, 0, 0])
        // Exported again without its metadata: nothing says it is another shot, and the time known stays.
        try JPEGFixture.write(file, color: 130)
        scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([scan.updated, scan.added, scan.missing], [1, 0, 0])
        var work = try await ready(f)["DSC_0001.jpg"]!; XCTAssertEqual(work.id, id); XCTAssertEqual(work.fields.captureLocal, "2026-11-18T09:00:00")
        // The camera's clock put right in Lightroom: the same shot still, at its right time, matched to its original by it.
        try JPEGFixture.write(file, color: 140, make: "NIKON CORPORATION", model: "NIKON Z f", date: "2026:11:18 10:00:00", subsecond: "54")
        scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([scan.updated, scan.added, scan.missing], [1, 0, 0])
        work = try await ready(f)["DSC_0001.jpg"]!
        XCTAssertEqual(work.id, id); XCTAssertEqual(work.fields.captureLocal, "2026-11-18T10:00:00"); XCTAssertEqual(work.fields.originalEXIFDateTime, "2026:11:18 10:00:00")
        let detail = try await f.store.photoDetail(id: id); XCTAssertTrue(detail.isNonBird)
        try await f.store.close()
    }

    func testWhatTellsAnotherShotFromTheSameOneExportedAgain() throws {
        func metadata(_ time: String?, _ part: String?, _ model: String? = "NIKON Z f") -> JPEGMetadata {
            JPEGMetadata(originalDateTime: time, captureLocal: nil, utcOffsetMinutes: nil, subsecond: part, make: nil, model: model, lens: nil, pixelWidth: 1, pixelHeight: 1, orientation: 1, rawJSON: "{}")
        }
        let nine = "2026:11:18 09:00:00", ten = "2026:11:18 10:00:00"
        let was = (time: Optional(nine), subsecond: Optional("54"), model: Optional("NIKON Z f"))
        XCTAssertFalse(WorksFolderScanner.isAnotherShot(metadata(nine, "54"), than: was))
        XCTAssertFalse(WorksFolderScanner.isAnotherShot(metadata(nine, nil), than: was), "an export may leave the part of the second out")
        XCTAssertFalse(WorksFolderScanner.isAnotherShot(metadata(ten, "54"), than: was), "the clock put right")
        XCTAssertFalse(WorksFolderScanner.isAnotherShot(metadata(nil, nil), than: was), "no time, nothing to tell by")
        XCTAssertTrue(WorksFolderScanner.isAnotherShot(metadata(nine, "60"), than: was), "the next frame of the burst")
        XCTAssertTrue(WorksFolderScanner.isAnotherShot(metadata(ten, "60"), than: was))
        XCTAssertTrue(WorksFolderScanner.isAnotherShot(metadata(ten, nil), than: was))
        XCTAssertTrue(WorksFolderScanner.isAnotherShot(metadata(ten, "54", "X-T5"), than: was), "another camera, the same part of a second by chance")
        XCTAssertTrue(WorksFolderScanner.isAnotherShot(metadata(ten, "54", nil), than: was), "no camera named: nothing says it is the same one")
        XCTAssertTrue(WorksFolderScanner.isAnotherShot(metadata(ten, "54"), than: (time: nine, subsecond: "54", model: nil)))
    }

    /// Another shot saved under an old name is a new work; the old one is found where it went, or said not to be found,
    /// and keeps what was said of it.
    func testAnotherShotUnderAnOldNameIsAnotherWork() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        let file = f.works.appendingPathComponent("img.jpg"), aside = f.temp.url.appendingPathComponent("aside.jpg")
        try JPEGFixture.write(file, color: 20, date: "2026:11:18 09:00:00", subsecond: "54")
        try JPEGFixture.write(f.works.appendingPathComponent("other.jpg"), color: 90, date: "2026:11:18 10:00:00")
        _ = try await f.store.scanWorksFolder(personID: f.person)
        let old = try await ready(f)["img.jpg"]!.id; try await markNonBird(f, old)
        // Renamed in the folder, and its name taken in one go.
        try FileManager.default.moveItem(at: file, to: f.works.appendingPathComponent("moved.jpg"))
        try JPEGFixture.write(file, color: 240, date: "2026:12:09 16:30:00", subsecond: "07")
        var scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([scan.added, scan.relinked, scan.missing, scan.updated], [1, 1, 0, 0])
        var works = try await ready(f)
        XCTAssertEqual(works["moved.jpg"]?.id, old); XCTAssertEqual(works["img.jpg"]?.fields.captureLocal, "2026-12-09T16:30:00")
        var detail = try await f.store.photoDetail(id: works["img.jpg"]!.id); XCTAssertFalse(detail.isNonBird)
        // Now gone from the folder altogether under a third shot: not found, at once, the folder being read in full.
        try FileManager.default.moveItem(at: f.works.appendingPathComponent("moved.jpg"), to: aside)
        try JPEGFixture.write(f.works.appendingPathComponent("moved.jpg"), color: 200, date: "2026:12:10 08:00:00", subsecond: "11")
        scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([scan.added, scan.relinked, scan.missing], [1, 0, 1])
        let missing = try await f.store.missingWorks(personIDs: [f.person]); XCTAssertEqual(missing.map(\.id), [old])
        scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([scan.added, scan.relinked, scan.missing, scan.updated], [0, 0, 0, 0], "nothing left to settle")
        try FileManager.default.moveItem(at: aside, to: f.works.appendingPathComponent("back.jpg"))
        scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(scan.relinked, 1)
        works = try await ready(f); XCTAssertEqual(works["back.jpg"]?.id, old); XCTAssertEqual(works.count, 4)
        detail = try await f.store.photoDetail(id: old); XCTAssertTrue(detail.isNonBird)
        let check = try await f.store.verifyLibrary(); XCTAssertEqual(check.issueCount, 0)
        try await f.store.close()
    }

    /// The old file renamed, and its name given to a shot whose part of a second is the same by chance, once from another
    /// camera than the (unnamed) first and once from the same: the record goes with its content. The same shot exported
    /// again beside its renamed first export keeps its record in its place.
    func testARecordGoesWithItsContentWhenItsNameIsTaken() async throws {
        for (was, now) in [(nil, "Camera 2"), ("Camera 2", nil), ("Camera 2", "Camera 2"), (nil, nil)] as [(String?, String?)] {
            let f = try await fixture(); defer { f.temp.remove() }
            let file = f.works.appendingPathComponent("img.jpg"), moved = f.works.appendingPathComponent("moved.jpg")
            try JPEGFixture.write(file, color: 20, model: was, date: "2026:11:18 09:00:00")
            _ = try await f.store.scanWorksFolder(personID: f.person)
            let old = try await ready(f)["img.jpg"]!.id; try await markNonBird(f, old)
            try FileManager.default.moveItem(at: file, to: moved); try JPEGFixture.write(file, color: 245, model: now, date: "2026:12:09 16:30:00")
            let scan = try await f.store.scanWorksFolder(personID: f.person), works = try await ready(f), name = "\(was ?? "-") → \(now ?? "-")"
            XCTAssertEqual([scan.added, scan.relinked, scan.updated, scan.missing], [1, 1, 0, 0], name); XCTAssertEqual(works["moved.jpg"]?.id, old, name)
            let fresh = try await f.store.photoDetail(id: works["img.jpg"]!.id); XCTAssertFalse(fresh.isNonBird, name)
            try await f.store.close()
        }
        let f = try await fixture(); defer { f.temp.remove() }
        let file = f.works.appendingPathComponent("img.jpg")
        try JPEGFixture.write(file, color: 20, date: "2026:11:18 09:00:00"); _ = try await f.store.scanWorksFolder(personID: f.person)
        let old = try await ready(f)["img.jpg"]!.id
        try FileManager.default.moveItem(at: file, to: f.works.appendingPathComponent("first export.jpg")); try JPEGFixture.write(file, color: 60, date: "2026:11:18 09:00:00")
        let scan = try await f.store.scanWorksFolder(personID: f.person), works = try await ready(f)
        XCTAssertEqual([scan.added, scan.updated], [1, 1]); XCTAssertEqual(works["img.jpg"]?.id, old); try await f.store.close()
    }

    /// Two frames of one burst, the same second, with their names exchanged: each keeps its own record.
    func testTwoFramesOfABurstThatTradeNamesKeepTheirRecords() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        let a = f.works.appendingPathComponent("a.jpg"), b = f.works.appendingPathComponent("b.jpg"), aside = f.works.appendingPathComponent("c.tmp")
        try JPEGFixture.write(a, color: 20, date: "2026:11:18 09:00:00", subsecond: "10"); try JPEGFixture.write(b, color: 90, date: "2026:11:18 09:00:00", subsecond: "60")
        _ = try await f.store.scanWorksFolder(personID: f.person)
        let before = try await ready(f).mapValues(\.id)
        let manager = FileManager.default
        try manager.moveItem(at: a, to: aside); try manager.moveItem(at: b, to: a); try manager.moveItem(at: aside, to: b)
        // The files keep their times; only a changed size or time is read again, as for any file put in another's place.
        try manager.setAttributes([.modificationDate: Date()], ofItemAtPath: a.path); try manager.setAttributes([.modificationDate: Date()], ofItemAtPath: b.path)
        let scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([scan.added, scan.relinked, scan.missing, scan.updated], [0, 2, 0, 0])
        let after = try await ready(f).mapValues(\.id); XCTAssertEqual(after["a.jpg"], before["b.jpg"]); XCTAssertEqual(after["b.jpg"], before["a.jpg"])
        try await f.store.close()
    }

    /// A species cover whose file another shot replaced is no cover any more: it would show the other bird.
    func testACoverReplacedByAnotherShotIsNotFoundInsteadOfShowingIt() async throws {
        let f = try await fixture(); defer { f.temp.remove() }
        let file = f.works.appendingPathComponent("img.jpg"); try JPEGFixture.write(file, color: 20, date: "2026:11:18 09:00:00", subsecond: "54")
        _ = try await f.store.scanWorksFolder(personID: f.person)
        let old = try await ready(f)["img.jpg"]!.id
        var species = TaxonFields(scientificName: "Alcedo atthis"); species.rank = .species; species.status = .accepted
        let taxon = try await f.store.saveTaxon(species)
        var edit = PhotoEdit(); edit.taxa = [.identify(taxon.id, .confirmed)]
        let token = try await f.store.photoDetail(id: old).editToken; _ = try await f.store.editPhotos([token], edit: edit)
        let stamp = try await f.store.speciesDetail(taxonID: taxon.id, personID: nil).coverStamp
        try await f.store.setSpeciesCover(taxonID: taxon.id, photoID: old, expectedCoverStamp: stamp)
        // Away for a while: the cover stays.
        let aside = f.temp.url.appendingPathComponent("aside.jpg"); try FileManager.default.moveItem(at: file, to: aside)
        var scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(scan.missing, 0)
        try JPEGFixture.write(file, color: 240, date: "2026:12:09 16:30:00", subsecond: "07")
        scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual([scan.added, scan.missing], [1, 1])
        let detail = try await f.store.photoDetail(id: old)
        XCTAssertEqual(detail.photo.fields.fileState, .missing); XCTAssertEqual(detail.taxa.map(\.link.fields.isRepresentative), [false]); XCTAssertEqual(detail.taxa.count, 1)
        try await f.store.close()
    }
}

/// The library's old copy of a work goes to the Trash only while the work's own file is there, the same, and another file.
final class LeftoverCopyTests: XCTestCase {
    /// A work copied into the library the old way and now read from the works folder. `copy` is the library's file.
    private func adopted() async throws -> (temp: TemporaryDirectory, store: LibraryStore, person: UUID, file: URL, copy: URL) {
        let temp = try TemporaryDirectory(), library = temp.url.appendingPathComponent("Library"), file = temp.url.appendingPathComponent("成片/img.jpg")
        let store = try await LibraryStore.openWithFamily(root: library), person = try await store.snapshot().people[0].id
        try JPEGFixture.write(file, date: "2026:11:18 09:00:00")
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(file)); draft.photographerID = person
        _ = try await store.importJPEGs([draft])
        await store.setWorksFolders([person: file.deletingLastPathComponent()])
        let scan = try await store.scanWorksFolder(personID: person); XCTAssertEqual(scan.adopted, 1)
        let offered = try await store.leftoverLibraryCopies(); XCTAssertEqual(offered.count, 1)
        return (temp, store, person, file, library.appendingPathComponent(offered[0].relativePath))
    }
    /// What would go to the Trash for the copies offered, with nothing really moved.
    private func trashed(_ store: LibraryStore, _ offered: [LeftoverLibraryCopy]) async throws -> Int {
        try await store.trashLeftoverCopies(offered.map(\.relativePath)) { _ in }
    }

    func testACopyGoesWhileBothAreThere() async throws {
        let f = try await adopted(); defer { f.temp.remove() }
        let offered = try await f.store.leftoverLibraryCopies(), count = try await trashed(f.store, offered); XCTAssertEqual(count, 1)
        try await f.store.close()
    }

    /// Offered, then the folder's file goes or changes before the person confirms; or it is gone and only held back, not yet
    /// marked; or it cannot be read.
    func testTheCopyStaysWhenTheFolderFileIsGoneChangedOrUnreadable() async throws {
        let f = try await adopted(); defer { f.temp.remove() }
        let manager = FileManager.default, offered = try await f.store.leftoverLibraryCopies(), away = f.temp.url.appendingPathComponent("away.jpg")
        try manager.moveItem(at: f.file, to: away)
        var count = try await trashed(f.store, offered); XCTAssertEqual(count, 0, "gone")
        let scan = try await f.store.scanWorksFolder(personID: f.person); XCTAssertEqual(scan.held.count, 1)
        var now = try await f.store.leftoverLibraryCopies(); XCTAssertEqual(now, [], "held back, so not offered")
        try JPEGFixture.write(f.file, color: 200, date: "2026:12:01 17:00:00")
        count = try await trashed(f.store, offered); XCTAssertEqual(count, 0, "another picture there")
        now = try await f.store.leftoverLibraryCopies(); XCTAssertEqual(now, [])
        // The same size and time, but not the same content: only reading it in full tells.
        let times = try manager.attributesOfItem(atPath: away.path)
        var bytes = try Data(contentsOf: away); bytes[bytes.count - 3] ^= 0xFF; try manager.removeItem(at: f.file); try bytes.write(to: f.file)
        try manager.setAttributes([.modificationDate: times[.modificationDate]!], ofItemAtPath: f.file.path)
        count = try await trashed(f.store, offered); XCTAssertEqual(count, 0, "damaged since it was read")
        try manager.removeItem(at: f.file); try manager.moveItem(at: away, to: f.file)
        try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: f.file.path)
        count = try await trashed(f.store, offered); XCTAssertEqual(count, 0, "cannot be read")
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.file.path)
        count = try await trashed(f.store, offered); XCTAssertEqual(count, 1, "back as it was")
        XCTAssertTrue(manager.fileExists(atPath: f.copy.path), "nothing was moved by these checks themselves")
        try await f.store.close()
    }

    /// The folder's file is a hard link to the library's copy: one file under two names, so there is no second one to rely on.
    func testOneFileUnderTwoNamesIsNoSecondCopy() async throws {
        let f = try await adopted(); defer { f.temp.remove() }
        let manager = FileManager.default, offered = try await f.store.leftoverLibraryCopies()
        let time = try manager.attributesOfItem(atPath: f.file.path)[.modificationDate]!
        try manager.removeItem(at: f.file); try manager.linkItem(at: f.copy, to: f.file); try manager.setAttributes([.modificationDate: time], ofItemAtPath: f.file.path)
        let count = try await trashed(f.store, offered); XCTAssertEqual(count, 0)
        try await f.store.close()
    }
}
