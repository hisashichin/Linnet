import XCTest
@testable import LinnetCore

final class ArchiveRepairTests: XCTestCase, @unchecked Sendable {
    private func source(_ f: EditingFixture, _ name: String) throws -> JPEGSource { try JPEGInspector.inspect(f.sourceRoot.appendingPathComponent(name)) }
    private func token(_ f: EditingFixture, _ id: UUID) async throws -> PhotoEditToken { try await f.store.photoDetail(id: id).editToken }

    func testMissingAndDamagedPhotosAreListedInsteadOfBlockingBackupAndRestore() async throws {
        try await withEditingFixture { f in
            try FileManager.default.removeItem(at: f.root.appendingPathComponent(f.h.fields.relativePath))
            try Data("TEST FIXTURE corrupt".utf8).write(to: f.root.appendingPathComponent(f.w.fields.relativePath))
            let report = try await f.store.verifyLibrary()
            XCTAssertFalse(report.isHealthy); XCTAssertTrue(report.isUsable)
            XCTAssertEqual(Set(report.photoIssues.map(\.kind)), [.missing, .damaged])
            let parent = f.root.deletingLastPathComponent(), target = parent.appendingPathComponent("Partial"), restored = parent.appendingPathComponent("PartialRestored")
            let backup = try await f.store.createBackup(at: target, allowsPhotoIssues: true)
            XCTAssertEqual(Set(backup.photoIssues.compactMap(\.photoID)), [f.h.id, f.w.id]); XCTAssertEqual(backup.readyPhotos, 1)
            let inspected = try LibraryBackup.inspect(at: target)
            XCTAssertEqual(inspected.photoIssues, backup.photoIssues)
            let result = try LibraryBackup.restore(inspected, to: restored)
            XCTAssertEqual(result.photoIssues.count, 2)
            let store = try await LibraryStore.openWithFamily(root: restored, mode: .existing)
            assertCSVEqual(try await store.photoDetail(id: f.h.id).photo.fields, f.h.fields); try await store.close()
            // A backup that loses another photo afterwards no longer matches its own list.
            try FileManager.default.removeItem(at: target.appendingPathComponent(f.reference.fields.relativePath))
            XCTAssertThrowsError(try LibraryBackup.inspect(at: target))
        }
    }

    func testDatabaseDamageStillBlocksEvenWhenPhotoIssuesAreAllowed() async throws {
        try await withEditingFixture { f in
            let photo = f.root.appendingPathComponent(f.h.fields.relativePath)
            try FileManager.default.removeItem(at: photo)
            try FileManager.default.createSymbolicLink(at: photo, withDestinationURL: f.sourceRoot)
            let target = f.root.deletingLastPathComponent().appendingPathComponent("Blocked")
            do { _ = try await f.store.createBackup(at: target, allowsPhotoIssues: true); XCTFail() } catch { }
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        }
    }

    func testReimportingOriginalRepairsDamagedFileAndKeepsTheBadBytesAside() async throws {
        try await withEditingFixture { f in
            let url = f.root.appendingPathComponent(f.h.fields.relativePath)
            try Data("TEST FIXTURE corrupt".utf8).write(to: url)
            let result = try await f.store.importJPEGs([JPEGImportDraft(source: source(f, "TEST_FIXTURE_HC.jpg"))])
            XCTAssertEqual(result.restored, 1)
            let healthy = try await f.store.verifyLibrary().isHealthy; XCTAssertTrue(healthy)
            let aside = try FileManager.default.contentsOfDirectory(atPath: f.root.appendingPathComponent("ImportLogs/Quarantine").path)
            XCTAssertEqual(aside.count, 1)
            assertCSVEqual(try await f.store.photoDetail(id: f.h.id).photo.fields, f.h.fields)
        }
    }

    func testCaptureTimeAndDeviceCanBeCorrectedAndReset() async throws {
        try await withEditingFixture { f in
            let camera = try await f.store.snapshot().cameras.first { $0.isActive }!.id
            var edit = PhotoEdit(); edit.correctedCaptureLocal = .set("2026-02-03T04:05:06"); edit.correctedOffsetMinutes = .set(540); edit.cameraDeviceID = .set(camera)
            try await f.store.editPhotos([token(f, f.h.id)], edit: edit)
            var fields = try await f.store.photoDetail(id: f.h.id).photo.fields
            XCTAssertEqual(fields.correctedCaptureLocal, "2026-02-03T04:05:06"); XCTAssertEqual(fields.correctedOffsetMinutes, 540); XCTAssertEqual(fields.cameraDeviceID, camera)
            XCTAssertEqual(fields.captureLocal, f.h.fields.captureLocal); XCTAssertEqual(fields.originalEXIFDateTime, f.h.fields.originalEXIFDateTime)
            var bad = PhotoEdit(); bad.correctedCaptureLocal = .set("2026-02-31T00:00:00")
            do { try await f.store.editPhotos([token(f, f.h.id)], edit: bad); XCTFail() } catch { }
            var reset = PhotoEdit(); reset.correctedCaptureLocal = .set(nil)
            try await f.store.editPhotos([token(f, f.h.id)], edit: reset)
            fields = try await f.store.photoDetail(id: f.h.id).photo.fields
            XCTAssertNil(fields.correctedCaptureLocal); XCTAssertNil(fields.correctedOffsetMinutes)
        }
    }

    func testRemovedPhotoLeavesArchiveKeepsFileAndRestoresEveryLink() async throws {
        try await withEditingFixture { f in
            var edit = PhotoEdit(); edit.taxa = [.identify(f.a.id, .confirmed)]; edit.addObservations = [f.observation.id]
            try await f.store.editPhotos([token(f, f.h.id)], edit: edit)
            let stamp = try await f.store.speciesDetail(taxonID: f.a.id, personID: nil).coverStamp
            try await f.store.setSpeciesCover(taxonID: f.a.id, photoID: f.h.id, expectedCoverStamp: stamp)
            let before = try await f.store.photoDetail(id: f.h.id)
            do { try await f.store.removePhotos([before.editToken], reason: " "); XCTFail() } catch { }
            try await f.store.removePhotos([before.editToken], reason: "重复导出")
            assertCSVEqual(try await f.store.readyPhotos().map(\.id).contains(f.h.id), false)
            assertCSVEqual(try await f.store.removedPhotos().map(\.id), [f.h.id]); assertCSVEqual(try await f.store.removedPhotoCount(), 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: f.root.appendingPathComponent(f.h.fields.relativePath).path))
            let healthy = try await f.store.verifyLibrary().isHealthy; XCTAssertTrue(healthy)
            // Choosing the same file again brings back the same record, links included.
            let result = try await f.store.importJPEGs([JPEGImportDraft(source: source(f, "TEST_FIXTURE_HC.jpg"))])
            XCTAssertEqual(result.restored, 1)
            let after = try await f.store.photoDetail(id: f.h.id)
            XCTAssertEqual(after.taxa.map(\.taxon.id), [f.a.id]); XCTAssertTrue(after.taxa[0].link.fields.isRepresentative)
            XCTAssertEqual(after.observations.map(\.observation.id), [f.observation.id])
            assertCSVEqual(try await f.store.removedPhotos().count, 0); assertCSVEqual(try await f.store.removedPhotoCount(), 0)
        }
    }

    func testConfirmedMappingCanBeCorrectedWithReasonAndMovesOnlyItsRecords() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([CSVFixture.row(name: "Alcedo atthis"), CSVFixture.row(name: "Vulpes vulpes")]))))
        for name in ["Alcedo atthis", "Vulpes vulpes"] {
            let mapping = try await f.store.taxonMappings().first { $0.fields.originalScientificName == name }!
            var taxon = TaxonFields(scientificName: name); taxon.rank = .species; taxon.status = .accepted
            try await f.store.confirmTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, newTaxon: taxon)
        }
        let mapping = try await f.store.taxonMappings().first { $0.fields.originalScientificName == "Alcedo atthis" }!
        let other = try await f.store.createTaxon(TaxonFields(scientificName: "Ceyx erithaca"))
        let usage = try await f.store.taxonMappingUsage(id: mapping.id); XCTAssertEqual(usage, 1)
        do { try await f.store.correctTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: other.id, reason: ""); XCTFail() } catch { }
        let moved = try await f.store.correctTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: other.id, reason: "选错物种")
        XCTAssertEqual(moved, 1)
        let observations = try await f.store.observations()
        XCTAssertEqual(observations.filter { $0.fields.taxonID == other.id }.map(\.fields.originalScientificName), ["Alcedo atthis"])
        XCTAssertEqual(observations.filter { $0.fields.taxonID != other.id }.map(\.fields.originalScientificName), ["Vulpes vulpes"])
        do { try await f.store.correctTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: other.id, reason: "x"); XCTFail() } catch { }
    }

    func testOfficialCSVInstallsOnceAndMatchesPendingNames() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var kingfisher = CSVFixture.row(name: "Alcedo atthis"); kingfisher["Taxonomic Order"] = "10"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([kingfisher, CSVFixture.row(name: "Not a bird")]))))
        do { _ = try await f.store.previewInstalledEBirdMatch(); XCTFail() } catch { }
        let csv = Data("TAXON_ORDER,CATEGORY,SPECIES_CODE,TAXON_CONCEPT_ID,PRIMARY_COM_NAME,SCI_NAME,ORDER,FAMILY,SPECIES_GROUP,REPORT_AS\n10,species,comkin1,avibase-TEST1,Common Kingfisher,Alcedo atthis,Coraciiformes,Alcedinidae (Kingfishers),Kingfishers,\n".utf8)
        do { _ = try await f.store.installEBirdReference(csv: csv, filename: "taxonomy.csv"); XCTFail() } catch { }
        _ = try await f.store.installEBirdReference(csv: csv, filename: "eBird_taxonomy_v2025.csv")
        _ = try await f.store.installEBirdReference(csv: csv, filename: "eBird_taxonomy_v2025 (1).csv")
        assertCSVEqual(try await f.store.installedEBirdReferences().map(\.version), ["2025"])
        // 检查新版 then downloads the very same file: it records the file's own address, not the download page, and is
        // still the release already here, not a conflict.
        let downloaded = TaxonomyReferenceManifest(version: "2025", sha256: ImportCanonical.hash(csv), sourceURL: URL(string: "https://www.birds.cornell.edu/clementschecklist/wp-content/uploads/eBird_taxonomy_v2025.csv")!,
            citation: "Same bytes, fetched from the file's own address", retrievedOn: "2026-12-05")
        _ = try await f.store.previewEBirdReferenceUpdate(csv: csv, manifest: downloaded)
        assertCSVEqual(try await f.store.installedEBirdReferences().map(\.version), ["2025"])
        let plan = try await f.store.previewInstalledEBirdMatch()
        XCTAssertEqual(plan.automaticCount, 1); XCTAssertEqual(plan.unmatchedCount, 1)
        let receipt = try await f.store.applyEBirdTaxonomy(planID: plan.id)
        XCTAssertEqual(receipt.applied.count, 1)
        let confirmed = try await f.store.observations().filter { $0.fields.identificationStatus == .confirmed }
        XCTAssertEqual(confirmed.map(\.fields.originalScientificName), ["Alcedo atthis"])
    }
}
