import Foundation
import XCTest
@testable import LinnetCore

final class PhotoImportTests: XCTestCase, @unchecked Sendable {
    private func draft(_ url: URL, person: Person) throws -> JPEGImportDraft {
        var value = JPEGImportDraft(source: try JPEGInspector.inspect(url)); value.photographerID = person.id; return value
    }

    func testSafeCopyDeduplicationThumbnailsAndReopen() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let url = temp.url.appendingPathComponent("Source/Original.JPG")
        try JPEGFixture.write(url, make: "NIKON CORPORATION", model: "NIKON Z 8", date: "2024:01:02 03:04:05")
        let before = try Data(contentsOf: url)
        let root = temp.url.appendingPathComponent("Library")
        let store = try await LibraryStore.openWithFamily(root: root)
        let person = try await store.snapshot().people[0]
        let input = try draft(url, person: person)
        let preview = try await store.previewJPEGImport([input])
        XCTAssertEqual(preview[0].fields?.relativePath, "Photos/2024/01/02/20240102_030405_HC_Z8_Original.jpg")
        let result = try await store.importJPEGs([input])
        XCTAssertEqual(result.imported, 1); XCTAssertEqual(result.failed, 0)
        let photos = try await store.readyPhotos()
        XCTAssertEqual(photos.count, 1); XCTAssertNil(photos[0].fields.utcOffsetMinutes)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(photos[0].fields.relativePath)), before)
        XCTAssertEqual(try Data(contentsOf: url), before)
        let thumbnail = try await store.photoImageData(id: photos[0].id)
        XCTAssertFalse(thumbnail.isEmpty)
        let again = try await store.importJPEGs([input])
        XCTAssertEqual(again.duplicates, 1); XCTAssertEqual(again.imported, 0)
        try await store.close()
        let reopened = try await LibraryStore.openWithFamily(root: root)
        let restored = try await reopened.readyPhotos()
        XCTAssertEqual(restored, photos)
        let health = try await reopened.checkHealth(); XCTAssertTrue(health.isHealthy)
        let batches = try await reopened.photoImportBatches(); XCTAssertEqual(batches.count, 2)
        try await reopened.close()
    }

    func testSameNameDifferentBytesNeverOverwritesAndTwoPhotographersRemainSeparate() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let a = temp.url.appendingPathComponent("A/bird.jpg"); let b = temp.url.appendingPathComponent("B/BIRD.JPG")
        try JPEGFixture.write(a, color: 20); try JPEGFixture.write(b, color: 200)
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let people = try await store.snapshot().people
        let one = try draft(a, person: people[0]); let two = try draft(b, person: people[0])
        let preview = try await store.previewJPEGImport([one, two])
        XCTAssertNotEqual(preview[0].fields?.relativePath, preview[1].fields?.relativePath)
        XCTAssertTrue(preview[1].fields!.relativePath.hasSuffix("__2.jpg"))
        let result = try await store.importJPEGs([one, two]); XCTAssertEqual(result.imported, 2)
        try JPEGFixture.write(b, color: 240)
        let wc = try draft(b, person: people[1]); _ = try await store.importJPEGs([wc])
        let hcPhotos = try await store.readyPhotos(personID: people[0].id)
        let wcPhotos = try await store.readyPhotos(personID: people[1].id)
        XCTAssertEqual(hcPhotos.count, 2); XCTAssertEqual(wcPhotos.count, 1)
        XCTAssertEqual(hcPhotos[0].fields.photographerPersonID, people[0].id)
        try await store.close()
    }

    /// 整理 lists a member's own imports: an import counts only that member's photos, and one without any is left out.
    func testImportsAreListedForTheMemberWhosePhotosTheyHold() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let a = temp.url.appendingPathComponent("A/one.jpg"), b = temp.url.appendingPathComponent("A/two.jpg"), c = temp.url.appendingPathComponent("B/three.jpg")
        try JPEGFixture.write(a, color: 20); try JPEGFixture.write(b, color: 90); try JPEGFixture.write(c, color: 160)
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let people = try await store.snapshot().people
        _ = try await store.importJPEGs([try draft(a, person: people[0]), try draft(b, person: people[1])])
        _ = try await store.importJPEGs([try draft(c, person: people[0])])
        let all = try await store.photoImportBatches(), hc = try await store.photoImportBatches(personID: people[0].id), wc = try await store.photoImportBatches(personID: people[1].id)
        XCTAssertEqual(all.map(\.readyCount).sorted(), [1, 2])
        XCTAssertEqual(hc.map(\.readyCount), [1, 1])
        XCTAssertEqual(wc.map(\.readyCount), [1])
        // The import's page lists the same photos its count is made of.
        let mixed = all.first { $0.readyCount == 2 }!.id
        let hcItems = try await store.photoImportItems(batchID: mixed, personID: people[0].id), allItems = try await store.photoImportItems(batchID: mixed)
        XCTAssertEqual(hcItems.map(\.originalFilename), ["one.jpg"]); XCTAssertEqual(allItems.count, 2)
        try await store.close()
    }

    func testExternalReferenceRequiresAttributionAndHasNoPersonalIdentity() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let url = temp.url.appendingPathComponent("Source/bird.jpg"); try JPEGFixture.write(url)
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        var input = JPEGImportDraft(source: try JPEGInspector.inspect(url)); input.mediaRole = .externalReference
        let bad = try await store.previewJPEGImport([input]); XCTAssertNotNil(bad[0].issue)
        input.attribution.author = "TEST FIXTURE author"; input.attribution.sourceURL = "https://example.org/bird"
        input.attribution.license = "CC0 TEST FIXTURE"; input.attribution.licenseURL = "https://example.org/license"
        let result = try await store.importJPEGs([input]); XCTAssertEqual(result.imported, 1)
        let photo = try await store.readyPhotos()[0]
        XCTAssertEqual(photo.fields.mediaRole, .externalReference); XCTAssertNil(photo.fields.photographerPersonID)
        XCTAssertNil(photo.fields.captureLocal); XCTAssertTrue(photo.fields.relativePath.contains("UNDATED_NOTIME_REF_UNK"))
        try await store.close()
    }

    func testChangedSourceAndSimulatedDiskFullLeaveNoReadyRecordOrOriginalDamage() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let url = temp.url.appendingPathComponent("Source/bird.jpg"); try JPEGFixture.write(url)
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let person = try await store.snapshot().people[0]
        let input = try draft(url, person: person)
        try JPEGFixture.write(url, color: 250)
        let changed = try await store.importJPEGs([input]); XCTAssertEqual(changed.failed, 1)
        let current = try Data(contentsOf: url)
        let updated = try draft(url, person: person)
        let full = try await store.runJPEGImport([updated], fault: .diskFull)
        XCTAssertEqual(full.failed, 1)
        let photos = try await store.readyPhotos(); XCTAssertTrue(photos.isEmpty)
        XCTAssertEqual(try Data(contentsOf: url), current)
        try await store.close()
    }

    func testCancellationKeepsCommittedItemsAndCancelsRemainingOnes() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let person = try await store.snapshot().people[0]
        var inputs: [JPEGImportDraft] = []
        for i in 0..<3 {
            let url = temp.url.appendingPathComponent("Source/\(i).jpg"); try JPEGFixture.write(url, color: UInt8(i * 70))
            inputs.append(try draft(url, person: person))
        }
        let task = Task {
            try await store.importJPEGs(inputs) { progress in
                if progress.completed == 1 && !progress.filename.isEmpty { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let result = try await task.value
        XCTAssertTrue(result.cancelled); XCTAssertEqual(result.imported, 1)
        let photos = try await store.readyPhotos(); XCTAssertEqual(photos.count, 1)
        let items = try await store.photoImportItems(batchID: result.batchID)
        XCTAssertEqual(items.filter { $0.status == "cancelled" }.count, 2)
        XCTAssertEqual(items.first { $0.status == "ready" }?.photoID, photos.first?.id, "a saved file points at the work it became")
        try await store.close()
    }

    func testACameraFirstSeenInEXIFJoinsTheLibraryWithANameAndCode() async throws {
        XCTAssertEqual(CameraIdentity.suggestion(make: "NIKON CORPORATION", model: "NIKON Z f", takenCodes: [])?.displayName, "Nikon Z f")
        XCTAssertEqual(CameraIdentity.suggestion(make: "NIKON CORPORATION", model: "NIKON Z f", takenCodes: [])?.code, "ZF")
        XCTAssertEqual(CameraIdentity.suggestion(make: "NIKON CORPORATION", model: "NIKON Z f", takenCodes: ["zf"])?.code, "ZF2", "a taken code gets a number")
        XCTAssertEqual(CameraIdentity.suggestion(make: "Apple", model: "iPhone 18 Pro", takenCodes: [])?.displayName, "iPhone 18 Pro")
        XCTAssertEqual(CameraIdentity.suggestion(make: "Apple", model: "iPhone 18 Pro Max", takenCodes: [])?.code, "IPHONE18PROM", "at most twelve characters")
        XCTAssertNil(CameraIdentity.suggestion(make: "SONY", model: "  ", takenCodes: [])); XCTAssertNil(CameraIdentity.suggestion(make: "SONY", model: "SONY", takenCodes: []))
        // The brand's word is part of the model's own name.
        for (model, code) in [("OM-1", "OM1"), ("OM-5MarkII", "OM5MARKII")] {
            let camera = CameraIdentity.suggestion(make: "OM Digital Solutions", model: model, takenCodes: [])
            XCTAssertEqual(camera?.displayName, model); XCTAssertEqual(camera?.code, code)
        }

        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let first = temp.url.appendingPathComponent("Source/A.jpg"), second = temp.url.appendingPathComponent("Source/B.jpg")
        try JPEGFixture.write(first, make: "SONY", model: "ILCE-7RM5", date: "2024:01:02 03:04:05")
        try JPEGFixture.write(second, make: "SONY", model: "ILCE-7RM5", date: "2024:01:02 03:04:06")
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let person = try await store.snapshot().people[0], before = try await store.snapshot().cameras.count
        let inputs = [try draft(first, person: person), try draft(second, person: person)]
        // The plan already names the files with the code the camera will get; nothing is written yet.
        let preview = try await store.previewJPEGImport(inputs)
        XCTAssertTrue(preview.allSatisfy { $0.fields?.relativePath.contains("_HC_ILCE7RM5_") == true })
        var cameras = try await store.snapshot().cameras; XCTAssertEqual(cameras.count, before)
        let result = try await store.importJPEGs(inputs); XCTAssertEqual(result.imported, 2)
        let snapshot = try await store.snapshot(); cameras = snapshot.cameras
        XCTAssertEqual(cameras.count, before + 1, "one camera for both photos")
        let sony = try XCTUnwrap(cameras.first { $0.code == "ILCE7RM5" })
        XCTAssertEqual(sony.displayName, "Sony ILCE-7RM5"); XCTAssertEqual(sony.manufacturer, "SONY")
        XCTAssertEqual(snapshot.aliases.filter { $0.cameraDeviceID == sony.id }.count, 1)
        let photos = try await store.readyPhotos(); XCTAssertTrue(photos.allSatisfy { $0.fields.cameraDeviceID == sony.id })
        let counts = try await store.cameraPhotoCounts(); XCTAssertEqual(counts[sony.id], 2)
        try await store.close()
    }

    func testManualCorrectionPreservesEXIFAndUnknownDeviceIsNotGuessedFromFilename() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let url = temp.url.appendingPathComponent("Source/NIKON_Z8.jpg")
        try JPEGFixture.write(url, date: "2024:01:02 03:04:05")
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let snapshot = try await store.snapshot()
        var input = try draft(url, person: snapshot.people[0])
        input.correctedCaptureLocal = "2024-01-03T04:05:06"; input.correctedOffsetMinutes = -210
        let preview = try await store.previewJPEGImport([input])
        XCTAssertTrue(preview[0].fields!.relativePath.contains("20240103_040506_HC_UNK"))
        XCTAssertNil(preview[0].fields?.cameraDeviceID)
        input.cameraChoice = .device(snapshot.cameras[0].id)
        let result = try await store.importJPEGs([input]); XCTAssertEqual(result.imported, 1)
        let photo = try await store.readyPhotos()[0]
        XCTAssertEqual(photo.fields.captureLocal, "2024-01-02T03:04:05"); XCTAssertEqual(photo.fields.originalEXIFDateTime, "2024:01:02 03:04:05")
        XCTAssertEqual(photo.fields.correctedCaptureLocal, "2024-01-03T04:05:06"); XCTAssertEqual(photo.fields.correctedOffsetMinutes, -210)
        try await store.close()
    }

    func testSymlinkedDestinationAndUnregisteredCollisionArePreserved() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let root = temp.url.appendingPathComponent("Library")
        let url = temp.url.appendingPathComponent("Source/bird.jpg"); try JPEGFixture.write(url)
        let store = try await LibraryStore.openWithFamily(root: root)
        let input = try draft(url, person: try await store.snapshot().people[0])
        let preview = try await store.previewJPEGImport([input])
        let path = root.appendingPathComponent(preview[0].fields!.relativePath)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sentinel = Data("unregistered file must survive".utf8); try sentinel.write(to: path)
        let result = try await store.importJPEGs([input]); XCTAssertEqual(result.imported, 1)
        XCTAssertEqual(try Data(contentsOf: path), sentinel)
        try await store.close()
        let store2 = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Other"))
        let root2 = temp.url.appendingPathComponent("Other")
        try FileManager.default.removeItem(at: root2.appendingPathComponent("Photos"))
        try FileManager.default.createSymbolicLink(at: root2.appendingPathComponent("Photos"), withDestinationURL: temp.url.appendingPathComponent("Source"))
        let input2 = try draft(url, person: try await store2.snapshot().people[0])
        let blocked = try await store2.importJPEGs([input2]); XCTAssertEqual(blocked.failed, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), ["bird.jpg"])
        try await store2.close()
    }

    func testBatchDuplicatesAndMissingExistingCopyAreHandledWithoutChangingIdentity() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let a = temp.url.appendingPathComponent("Source/a.jpg"); let b = temp.url.appendingPathComponent("Source/b.jpg")
        try JPEGFixture.write(a); try FileManager.default.copyItem(at: a, to: b)
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        let people = try await store.snapshot().people
        let one = try draft(a, person: people[0]); let two = try draft(b, person: people[1])
        let result = try await store.importJPEGs([one, two])
        XCTAssertEqual(result.imported, 1); XCTAssertEqual(result.duplicates, 1)
        let photos = try await store.readyPhotos(); XCTAssertEqual(photos[0].fields.photographerPersonID, people[0].id)
        let original = try await store.originalPhotoURL(id: photos[0].id)
        try FileManager.default.removeItem(at: original)
        // The original may come back, but never as a second record and never under another photographer.
        let preview = try await store.previewJPEGImport([two]); XCTAssertNil(preview[0].issue); XCTAssertEqual(preview[0].restoresPhotoID, photos[0].id)
        let again = try await store.importJPEGs([two])
        XCTAssertEqual(again.restored, 1); XCTAssertEqual(again.imported, 0); XCTAssertEqual(again.failed, 0); XCTAssertEqual(again.duplicates, 0)
        XCTAssertEqual(try JPEGInspector.digest(original).hash, photos[0].fields.sha256)
        let after = try await store.readyPhotos()
        XCTAssertEqual(after.map(\.id), [photos[0].id]); XCTAssertEqual(after[0].fields.photographerPersonID, people[0].id)
        try await store.close()
    }
}
