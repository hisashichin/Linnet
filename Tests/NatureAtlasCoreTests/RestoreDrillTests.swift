import Foundation
import XCTest
@testable import NatureAtlasCore

/// 恢复演练: a library with one of everything people keep, backed up, its own folders taken away, restored at another
/// place, and held against the original row by row; then looked through again, which must change nothing. Run whenever
/// the backup, the schema or the works folders change. All of it is generated.
final class RestoreDrillTests: XCTestCase {
    private struct Archive {
        let temp: TemporaryDirectory, library: URL, works: URL, originals: URL
        let a: UUID, b: UUID
        /// Photos by the name they were made under.
        var photos: [String: UUID] = [:]
    }
    private static let taxonomy = "taxon_order,category,species_code,bio_concept_code,primary_com_name,sci_name,order1,family,species_group,sparse_report_as,report_as,four_letter_code,extinct,extinct_year\r\n"
        + [("comkin1", "Common Kingfisher", "Alcedo atthis", "Coraciiformes", "Alcedinidae (Kingfishers)"), ("gadwal", "Gadwall", "Mareca strepera", "Anseriformes", "Anatidae (Ducks)"), ("greegr", "Great Egret", "Ardea alba", "Pelecaniformes", "Ardeidae (Herons)")]
            .enumerated().map { "\($0 + 1),species,\($1.0),avibase-\($0),\($1.1),\($1.2),\($1.3),\($1.4),,,\($1.0),,0,\r\n" }.joined()
    private func label(_ code: String, _ name: String) -> BirdSpeciesLabel { BirdSpeciesLabel(index: 0, ebirdCode: code, scientificName: name, englishName: code, category: "species") }

    /// Two members; checklists of both, one withdrawn; a work kept in the library; works in a folder: one that took its
    /// original's species (a renamed export too), one of two species, one marked not a bird, one with its time corrected,
    /// one removed, a species cover; RAW files with stars and a flag beside them; an avatar; permanent numbers.
    private func makeArchive() async throws -> Archive {
        let temp = try TemporaryDirectory(), library = temp.url.appendingPathComponent("资料库"), works = temp.url.appendingPathComponent("成片"), originals = temp.url.appendingPathComponent("原片")
        let store = try await LibraryStore.openWithFamily(root: library), people = try await store.snapshot().people, a = people[0].id, b = people[1].id
        var archive = Archive(temp: temp, library: library, works: works, originals: originals, a: a, b: b)
        _ = try await store.installEBirdReference(csv: Data(Self.taxonomy.utf8), filename: "eBird_Taxonomy_v2026.csv")
        for (person, names) in [(a, ["Alcedo atthis", "Ardea alba"]), (b, ["Ardea alba"])] {
            let account = try await store.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: "synthetic " + person.uuidString.suffix(4)))
            for rows in [names.enumerated().map { CSVFixture.row(name: $1, id: "S_\(person.uuidString.prefix(4))_\($0)") } + [CSVFixture.row(name: "Mareca strepera", id: "S_\(person.uuidString.prefix(4))_gone")], names.enumerated().map { CSVFixture.row(name: $1, id: "S_\(person.uuidString.prefix(4))_\($0)") }] {
                let plan = try await store.previewObservationImport(ObservationCSVImporter.parse(CSVFixture.data(rows)), accountID: account.id, observerIDs: [person], policy: .reconcileChecklists)
                _ = try await store.importObservations(plan)
            }
        }
        // Kept inside the library since before works stayed in folders.
        let old = temp.url.appendingPathComponent("old/DSC_0900.jpg"); try JPEGFixture.write(old, color: 5, date: "2026:10:18 09:20:00", subsecond: "11")
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(old)); draft.photographerID = a; _ = try await store.importJPEGs([draft])
        // RAW files (a picture under a RAW's name: only its time and name are read) and what Lightroom keeps beside them.
        for (index, name) in ["DSC_1001", "DSC_1002", "DSC_1003"].enumerated() { try JPEGFixture.write(originals.appendingPathComponent("20261119 上野/\(name).NEF"), color: UInt8(60 + index), model: "NIKON Z f", date: "2026:11:19 13:0\(index):00", subsecond: "5\(index + 1)") }
        let shots = try OriginalScanner.scan(originals).sorted { $0.path < $1.path }; XCTAssertEqual(shots.map(\.capturedAt), ["2026-11-19T13:00:00", "2026-11-19T13:01:00", "2026-11-19T13:02:00"])
        try XMPRating.write(4, for: originals.appendingPathComponent(shots[0].path)); try XMPRating.write(flag: .picked, for: originals.appendingPathComponent(shots[0].path)); try XMPRating.write(flag: .rejected, for: originals.appendingPathComponent(shots[1].path))
        _ = try await store.decideOriginals([shots[0]], personID: a, choice: .label(label("comkin1", "Alcedo atthis")))
        _ = try await store.decideOriginals([shots[0]], personID: a, choice: .label(label("gadwal", "Mareca strepera")), adding: true)
        _ = try await store.decideOriginals([shots[1]], personID: a, choice: .label(label("greegr", "Ardea alba"))); _ = try await store.decideOriginals([shots[2]], personID: a, choice: .notBird)
        for (index, (name, minute, part)) in [("DSC_1001", 0, "51"), ("DSC_1001-Enhanced-NR", 0, "51"), ("DSC_1002", 1, "52"), ("飞机", 5, "60"), ("DSC_1005", 6, "61"), ("DSC_1006", 7, "62")].enumerated() {
            try JPEGFixture.write(works.appendingPathComponent("2026-11-19/\(name).jpg"), color: UInt8(90 + index * 20), model: "NIKON Z f", date: "2026:11:19 13:0\(minute):00", subsecond: part)
        }
        await store.setWorksFolders([a: works]); let scan = try await store.scanWorksFolder(personID: a); XCTAssertEqual(scan.added, 6)
        for photo in try await store.readyPhotos(personID: a) { archive.photos[(photo.fields.originalFilename as NSString).deletingPathExtension] = photo.id }
        func edit(_ name: String, _ change: (inout PhotoEdit) -> Void) async throws {
            var value = PhotoEdit(); change(&value); let token = try await store.photoDetail(id: archive.photos[name]!).editToken; _ = try await store.editPhotos([token], edit: value)
        }
        try await edit("飞机") { $0.nonBird = .set(true) }
        try await edit("DSC_1005") { $0.correctedCaptureLocal = .set("2026-11-19T14:06:00"); $0.correctedOffsetMinutes = .set(540); $0.title = .set("改过时间") }
        let egret = try await store.photoDetail(id: archive.photos["DSC_1002"]!).taxa[0].taxon.id
        try await edit("DSC_0900") { $0.taxa = [.identify(egret, .confirmed)] }
        try await store.setSpeciesCover(taxonID: egret, photoID: archive.photos["DSC_1002"]!, expectedCoverStamp: store.speciesDetail(taxonID: egret, personID: nil).coverStamp)
        try await store.removePhotos([store.photoDetail(id: archive.photos["DSC_1006"]!).editToken], reason: "演练")
        try await store.setPersonAvatar(personID: b, imageData: Data(contentsOf: old))
        _ = try await store.autoAdmitLifeDex(personIDs: [a, b])
        let total = try await store.personalLifeDex(personID: a).total; XCTAssertEqual(total, 3)
        let check = try await store.verifyLibrary(); XCTAssertEqual(check.issueCount, 0)
        try await store.close()
        return archive
    }

    /// Every row of every table, as text. `without` leaves out columns that say when something was last written.
    private func rows(_ root: URL, without skipped: Set<String> = []) throws -> [String: [String]] {
        let db = try SQLiteConnection(url: root.appendingPathComponent("atlas.sqlite"), readOnly: true); defer { try? db.close() }
        var result: [String: [String]] = [:]
        for table in try db.query("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").map({ try $0.string("name") }) {
            result[table] = try db.query("SELECT * FROM \"\(table)\"").map { row in row.values.filter { !skipped.contains($0.key) }.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "|") }.sorted()
        }
        return result
    }
    private func assertSame(_ a: [String: [String]], _ b: [String: [String]], _ what: String, line: UInt = #line) {
        XCTAssertEqual(Set(a.keys), Set(b.keys), what, line: line); XCTAssertGreaterThan(a.values.reduce(0) { $0 + $1.count }, 60, "the archive holds something of everything", line: line)
        for table in a.keys.sorted() where a[table] != b[table] {
            let left = Set(a[table]!), right = Set(b[table] ?? [])
            XCTFail("\(what): \(table)\n－ \(left.subtracting(right).sorted().prefix(3))\n＋ \(right.subtracting(left).sorted().prefix(3))", line: line)
        }
    }
    private func restored(_ archive: Archive, name: String) async throws -> URL {
        let store = try await LibraryStore.openWithFamily(root: archive.library, mode: .existing); await store.setWorksFolders([archive.a: archive.works])
        let backup = archive.temp.url.appendingPathComponent("备份 " + name); _ = try await store.createBackup(at: backup); try await store.close()
        let target = archive.temp.url.appendingPathComponent("恢复 " + name), result = try LibraryBackup.restore(LibraryBackup.inspect(at: backup), to: target)
        XCTAssertEqual(result.photoIssues, []); XCTAssertEqual(result.readyPhotos, 1, "works in a folder are not in the backup, and not missed from it")
        return target
    }
    /// What people see, read through the store: names, times, numbers, stars.
    private func assertAnswersHold(_ store: LibraryStore, _ archive: Archive, works: URL, originals: URL) async throws {
        func species(_ name: String) async throws -> Set<String> { try await Set(store.photoDetail(id: archive.photos[name]!).taxa.map(\.taxon.fields.scientificName)) }
        for name in ["DSC_1001", "DSC_1001-Enhanced-NR"] { let found = try await species(name); XCTAssertEqual(found, ["Alcedo atthis", "Mareca strepera"], name) }
        let plane = try await store.photoDetail(id: archive.photos["飞机"]!); XCTAssertTrue(plane.isNonBird); XCTAssertEqual(plane.taxa, [])
        let moved = try await store.photoDetail(id: archive.photos["DSC_1005"]!).photo.fields; XCTAssertEqual(moved.correctedCaptureLocal, "2026-11-19T14:06:00"); XCTAssertEqual(moved.title, "改过时间")
        for (name, id) in archive.photos where name != "DSC_1006" {
            let file = try await store.originalPhotoURL(id: id), photo = try await store.photoDetail(id: id).photo
            XCTAssertEqual(try JPEGInspector.digest(file).hash, photo.fields.sha256, name)
            if name != "DSC_0900" { XCTAssertTrue(file.resolvingSymlinksInPath().path.hasPrefix(works.resolvingSymlinksInPath().path), name) }
        }
        let numbers = try await store.personalLifeDex(personID: archive.a); XCTAssertEqual(numbers.total, 3)
        let avatar = try await store.personAvatar(personID: archive.b); XCTAssertNotNil(avatar)
        // The originals at their (other) place meet their decisions and their stars.
        let shots = try OriginalScanner.scan(originals).sorted { $0.path < $1.path }, decisions = try await store.originalDecisions(personID: archive.a)
        XCTAssertEqual(shots.map { decisions[OriginalIdentity($0)!]?.count }, [2, 1, 1])
        let files = shots.map { originals.appendingPathComponent($0.path) }, marks = XMPRating.marks(for: files)
        XCTAssertEqual(files.map { marks[$0] }, [XMPMarks(rating: 4, flag: .picked), XMPMarks(flag: .rejected), nil])
        let check = try await store.verifyLibrary(); XCTAssertEqual(check.issueCount, 0); XCTAssertTrue(check.isHealthy)
    }

    /// What was read of the originals goes with the library: in the backup, and on another Mac, where the originals folder is
    /// somewhere else, found again by its folders without identifying a photo anew.
    func testWhatWasReadOfTheOriginalsComesAlongToAnotherMac() async throws {
        let archive = try await makeArchive(); defer { archive.temp.remove() }
        let bare = try await restored(archive, name: "尚未识别"); XCTAssertFalse(FileManager.default.fileExists(atPath: LibraryLayout(root: bare).readings.path))
        let cache = OriginalsCache(root: archive.originals, directory: LibraryLayout(root: archive.library).readings), shots = try await cache.rescan(); XCTAssertEqual(shots.count, 3)
        let reading = BirdPhotoReading(imageSize: CGSize(width: 100, height: 80), areas: [])
        for shot in shots { await cache.record(reading, for: shot, model: "m") }
        try await cache.save()
        let target = try await restored(archive, name: "换机")
        let catalog = try String(contentsOf: archive.temp.url.appendingPathComponent("备份 换机/backup.json"), encoding: .utf8)
        XCTAssertTrue(catalog.contains("\"formatVersion\" : 3"), "an app that does not know of them refuses the backup by its number")
        let other = archive.temp.url.appendingPathComponent("另一台/原片"); try FileManager.default.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: archive.originals, to: other)
        for shot in shots { try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: other.appendingPathComponent(shot.path).path) }
        let there = OriginalsCache(root: other, directory: LibraryLayout(root: target).readings), found = try await there.rescan(), readings = await there.readings(found, model: "m")
        XCTAssertEqual(found.count, 3); XCTAssertEqual(readings.count, 3)
    }

    /// On the same Mac: every row as it was, after opening and after another look through the folder too, and nothing done
    /// in the restored library reaches the first.
    func testOnTheSameMacEveryRowComesBackAndAnotherLookChangesNothing() async throws {
        let archive = try await makeArchive(); defer { archive.temp.remove() }
        let before = try rows(archive.library), target = try await restored(archive, name: "同机")
        assertSame(before, try rows(archive.library), "making a backup changes nothing")
        assertSame(before, try rows(target), "restored")
        let store = try await LibraryStore.openWithFamily(root: target, mode: .existing); await store.setWorksFolders([archive.a: archive.works])
        try await assertAnswersHold(store, archive, works: archive.works, originals: archive.originals)
        for _ in 0..<2 {
            let scan = try await store.scanWorksFolder(personID: archive.a)
            XCTAssertEqual([scan.added, scan.relinked, scan.adopted, scan.updated, scan.missing, scan.held.count, scan.skipped.count], [0, 0, 0, 0, 0, 0, 0])
        }
        let receipt = try await store.autoAdmitLifeDex(personIDs: [archive.a, archive.b]); XCTAssertNil(receipt, "no number is given again")
        try await store.close()
        assertSame(before, try rows(target), "opened and looked through twice")
        let again = try await LibraryStore.openWithFamily(root: target, mode: .existing)
        var edit = PhotoEdit(); edit.title = .set("只在恢复的库里"); _ = try await again.editPhotos([again.photoDetail(id: archive.photos["DSC_1001"]!).editToken], edit: edit); try await again.close()
        assertSame(before, try rows(archive.library), "the first library is its own")
    }

    /// On another Mac: the backup, and copies of both folders made by hand (whose files carry the day they were copied).
    /// Until the folder is chosen the works show as not there for now; once it is, all of them are found and none twice.
    func testOnAnotherMacTheFoldersAreChosenAgainAndNothingIsDoubled() async throws {
        let archive = try await makeArchive(); defer { archive.temp.remove() }
        let target = try await restored(archive, name: "换机"), manager = FileManager.default
        let works = archive.temp.url.appendingPathComponent("新 Mac/作品"), originals = archive.temp.url.appendingPathComponent("新 Mac/RAW")
        try manager.createDirectory(at: works.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.copyItem(at: archive.works, to: works); try manager.copyItem(at: archive.originals, to: originals)
        for path in try manager.subpathsOfDirectory(atPath: works.path) where path.hasSuffix(".jpg") { try manager.setAttributes([.modificationDate: Date()], ofItemAtPath: works.appendingPathComponent(path).path) }
        // The one removed in the app was thrown away in the Finder since: nobody looks for it.
        try manager.removeItem(at: works.appendingPathComponent("2026-11-19/DSC_1006.jpg"))
        // The first Mac's folders are out of reach.
        for folder in [archive.works, archive.originals, archive.library] { try manager.moveItem(at: folder, to: folder.deletingLastPathComponent().appendingPathComponent("旧 " + folder.lastPathComponent)) }
        let store = try await LibraryStore.openWithFamily(root: target, mode: .existing)
        do { _ = try await store.scanWorksFolder(personID: archive.a); XCTFail("no folder yet") } catch { XCTAssertEqual(error as? WorksFolderError, .folderUnavailable) }
        let thumbnail = try await store.photoImageData(id: archive.photos["DSC_1001"]!); XCTAssertFalse(thumbnail.isEmpty, "its small picture came with the backup")
        do { _ = try await store.originalPhotoURL(id: archive.photos["DSC_1001"]!); XCTFail("not there yet") } catch { XCTAssertEqual(error as? WorksFolderError, .folderUnavailable) }
        let waiting = try await store.verifyLibrary(); XCTAssertTrue(waiting.isUsable); XCTAssertEqual(waiting.issueCount, 5)
        let held = try await store.missingWorks(personIDs: [archive.a]); XCTAssertEqual(held, [], "out of reach is not gone")

        await store.setWorksFolders([archive.a: works])
        let scan = try await store.scanWorksFolder(personID: archive.a)
        XCTAssertEqual([scan.added, scan.relinked, scan.adopted, scan.updated, scan.missing, scan.held.count], [0, 0, 0, 0, 0, 0])
        try await assertAnswersHold(store, archive, works: works, originals: originals)
        let receipt = try await store.autoAdmitLifeDex(personIDs: [archive.a, archive.b]); XCTAssertNil(receipt)
        try await store.close()
        // Only the files' new times were written down.
        let times: Set<String> = ["folder_modified_ms", "updated_at", "revision"]
        assertSame(try rows(archive.temp.url.appendingPathComponent("旧 资料库"), without: times), try rows(target, without: times), "after the folder was chosen")
    }
}
