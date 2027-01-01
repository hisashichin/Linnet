import AppKit
import Foundation
@testable import LinnetCore
import UniformTypeIdentifiers
import XCTest

/// A small generated picture, one plain colour each, taken at the given time.
func writeTestPicture(_ url: URL, gray: CGFloat, date: String) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: 0.4, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
    let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date]] as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
}

/// Opening a library, whichever way, gives it this Mac's works folders and leaves nothing of the last one behind.
@MainActor final class WorksFolderSwitchTests: XCTestCase {
    private var base: URL!
    private var keys: [String] = []
    override func setUp() async throws {
        base = TestFolder.url.appendingPathComponent("Atlas-WorksFolders-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }
    override func tearDown() async throws {
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        keys = []; try? FileManager.default.removeItem(at: base)
    }
    private func setFolder(_ url: URL, _ model: AppModel) async throws -> UUID {
        let person = try XCTUnwrap(model.selectedPersonID)
        keys.append(AppModel.worksKey(library: model.snapshot?.manifest.libraryID, person: person))
        await model.setWorksFolder(url, for: person)
        return person
    }
    private func firstWork(_ store: LibraryStore, _ person: UUID) async throws -> UUID {
        let works = try await store.readyPhotos(personID: person)
        return try XCTUnwrap(works.first?.id)
    }
    private func readable(_ model: AppModel, _ id: UUID) async throws -> Bool {
        let store = try await model.workspace.library()
        return (try? await store.originalPhotoURL(id: id)) != nil
    }

    /// 设为物种封面 on a finished photo, then 封面和裁切: the window starts with that photo, not the one the app ranks first; and a
    /// member's cover stays when another member chooses one of the same species.
    func testTheCoverWindowStartsWithThePhotoJustMadeTheCover() async throws {
        let model = AppModel(); await model.activateWithFamily(base.appendingPathComponent("Covers"))
        let store = try await model.workspace.library(), people = try XCTUnwrap(model.snapshot?.people); XCTAssertEqual(people.count, 2)
        var fields = TaxonFields(scientificName: "Ardea cinerea"); fields.status = .accepted; fields.lineage.className = "Aves"; let taxon = try await store.createTaxon(fields).id
        var works: [[UUID]] = []
        for (index, person) in people.enumerated() {
            let folder = base.appendingPathComponent("成片\(index)")
            for shot in 0..<2 { try writeTestPicture(folder.appendingPathComponent("DSC_\(index)\(shot).jpg"), gray: 0.1 + CGFloat(index * 2 + shot) * 0.2, date: "2026:11:18 09:\(index)\(shot):00") }
            model.choosePerspective(person.id); _ = try await setFolder(folder, model)
            let photos = try await store.readyPhotos(personID: person.id); XCTAssertEqual(photos.count, 2)
            for photo in photos { _ = try await store.identifyPhotos([store.photoDetail(id: photo.id).editToken], as: taxon, keepingOthers: false) }
            works.append(photos.map(\.id))
        }
        let browser = model.personalLifeDex
        func open(_ index: Int) async throws -> LifeDexCardRecord {
            model.choosePerspective(people[index].id); await browser.load(store: store, root: try XCTUnwrap(model.snapshot).root, people: people)
            return try XCTUnwrap(browser.cards.first { $0.id == taxon })
        }
        guard case .work(let first, nil)? = browser.picture(try await open(0)) else { return XCTFail("a finished photo") }
        let other = try XCTUnwrap(works[0].first { $0 != first }), cut = CoverCrop(x: 0, y: 0, width: 0.375, height: 0.5, aspect: 4.0 / 3)
        PhotoCopyStatus.shared.notice = nil; await model.setSpeciesCover(taxonID: taxon, photoID: other)
        var record = try await open(0); XCTAssertEqual(browser.picture(record), .work(other, nil)); XCTAssertEqual(browser.shownCover(record, originals: []), CoverChoice(picture: .work(other), crop: nil))
        // The first one, cut by hand; then the other made the cover again from its own page.
        await model.saveSpeciesCover(taxonID: taxon, personID: people[0].id, CoverChoice(picture: .work(first), crop: cut))
        record = try await open(0); XCTAssertEqual(browser.shownCover(record, originals: []), CoverChoice(picture: .work(first), crop: cut))
        await model.setSpeciesCover(taxonID: taxon, photoID: other)
        record = try await open(0); XCTAssertEqual(browser.shownCover(record, originals: []), CoverChoice(picture: .work(other), crop: nil))
        // Another member's own, set and taken back, leaves this one's as it is.
        _ = try await open(1); let theirs = works[1][1]; await model.setSpeciesCover(taxonID: taxon, photoID: theirs)
        record = try await open(1); XCTAssertEqual(browser.picture(record), .work(theirs, nil))
        record = try await open(0); XCTAssertEqual(browser.picture(record), .work(other, nil), "not taken away by another member's")
        await model.saveSpeciesCover(taxonID: taxon, personID: people[0].id, nil)
        let marked = try await store.markedSpeciesCover(taxonID: taxon); XCTAssertEqual(marked, theirs)
        record = try await open(0); XCTAssertEqual(browser.picture(record), .work(first, nil), "back to the app's own")
        XCTAssertNil(PhotoCopyStatus.shared.notice); try await model.workspace.close()
    }

    /// A card grows into its page: whatever was chosen for the species and for its outings apart, the page opens on the day of the card's own picture with
    /// that very picture, cut as on the card, before anything is read and after.
    func testAPageOpensWithThePictureOfItsCardAndKeepsIt() async throws {
        let model = AppModel(); await model.activateWithFamily(base.appendingPathComponent("Same"))
        let store = try await model.workspace.library(), person = try XCTUnwrap(model.selectedPersonID), people = try XCTUnwrap(model.snapshot?.people)
        let account = try await store.createSourceAccount(SourceAccountFields(personID: person, source: .ebird, username: "synthetic"))
        let csv = "Submission ID,Scientific Name,Count,Date,Time,Location,Location ID,Latitude,Longitude,Protocol\n"
            + "S1,Ardea cinerea,1,2026-11-18,09:00 AM,TEST,L1,35,139,Test\nS2,Ardea cinerea,1,2026-12-02,08:00 AM,TEST,L1,35,139,Test\nS3,Ardea cinerea,1,2026-12-02,01:00 PM,TEST TWO,L2,35.2,139.2,Test\n"
        _ = try await store.importObservations(try await store.previewObservationImport(ObservationCSVImporter.parse(Data(csv.utf8)), accountID: account.id, observerIDs: [person]))
        var fields = TaxonFields(scientificName: "Ardea cinerea"); fields.rank = .species; fields.status = .accepted; fields.lineage.className = "Aves"; let taxon = try await store.createTaxon(fields).id
        for mapping in try await store.taxonMappings() { try await store.confirmTaxonMapping(id: mapping.id, expectedRevision: mapping.metadata.revision, existingTaxonID: taxon) }
        let folder = base.appendingPathComponent("成片")
        for (index, time) in ["2026:11:18 09:10:00", "2026:11:18 09:20:00", "2026:12:02 14:10:00", "2026:12:02 14:20:00"].enumerated() { try writeTestPicture(folder.appendingPathComponent("DSC_000\(index).jpg"), gray: 0.1 + CGFloat(index) * 0.2, date: time) }
        _ = try await setFolder(folder, model)
        let works = try await store.readyPhotos(personID: person).sorted { SpeciesDay.taken($0) ?? "" < SpeciesDay.taken($1) ?? "" }; XCTAssertEqual(works.count, 4)
        for photo in works { _ = try await store.identifyPhotos([store.photoDetail(id: photo.id).editToken], as: taxon, keepingOthers: false) }
        _ = try await store.autoAdmitLifeDex(personIDs: [person])
        let browser = model.personalLifeDex, page = model.speciesPage, root = try XCTUnwrap(model.snapshot).root
        await browser.load(store: store, root: root, people: people)
        let visits = browser.visits(taxon); XCTAssertEqual(visits.map(\.time), ["09:00", "08:00", "13:00"])
        let one = CoverCrop(x: 0, y: 0, width: 0.375, height: 0.5, aspect: 4.0 / 3), other = CoverCrop(x: 0.25, y: 0.25, width: 0.375, height: 0.5, aspect: 4.0 / 3)
        func check(_ what: String, _ shown: LifeDexBrowserModel.Picture, on visit: SpeciesVisit, line: UInt = #line) async throws {
            await browser.load(store: store, root: root, people: people); await browser.refreshOriginalCovers(store: store)
            XCTAssertEqual(browser.picture(try XCTUnwrap(browser.cards.first { $0.id == taxon })), shown, what + ": the card", line: line)
            // The first time, and again with what was read then.
            for time in ["first", "again"] {
                if time == "first" { SpeciesPageModel.forget() }
                page.open(taxon, browser: browser, photo: nil, model: model)
                XCTAssertEqual(page.day?.id, visit.id, "\(what), \(time): the day", line: line); XCTAssertEqual(page.day?.cover, shown, "\(what), \(time): at once", line: line)
                await page.read(model, browser: browser)
                XCTAssertEqual(page.day?.id, visit.id, "\(what), \(time): the day, read", line: line); XCTAssertEqual(page.day?.cover, shown, "\(what), \(time): read", line: line); XCTAssertTrue(page.isWhereItOpened, line: line)
                page.close()
            }
        }
        try await check("nothing chosen", .work(works[2].id, nil), on: visits[2])
        // Another photo for the outing it was taken on, in the afternoon: the card takes it, and so does the page.
        try await browser.setOutingCover(CoverChoice(picture: .work(works[3].id), crop: other), outing: try XCTUnwrap(visits[2].outing), slot: try XCTUnwrap(visits[2].slot), store: store)
        XCTAssertEqual(browser.cards.first { $0.id == taxon }.flatMap(browser.cardWork)?.id, works[3].id, "known at once")
        try await check("for the outing", .work(works[3].id, other), on: visits[2])
        // One photo, cut in two ways; then another photo of that day; then one of another day.
        for (what, work, visit) in [("one photo, two cuts", works[3], visits[2]), ("two photos of a day", works[2], visits[2]), ("another day", works[1], visits[0])] {
            try await store.setSpeciesCoverChoice(CoverChoice(picture: .work(work.id), crop: one), personID: person, taxonID: taxon)
            try await check(what, .work(work.id, one), on: visit)
        }
        // The other days keep what was chosen for them.
        page.open(taxon, browser: browser, photo: nil, model: model); await page.read(model, browser: browser); XCTAssertEqual(page.days.last?.cover, .work(works[3].id, other)); page.close()
        // Clicked on 照片, a photo opens the page on its own day at once.
        SpeciesPageModel.forget(); page.open(taxon, browser: browser, photo: works[2], model: model); XCTAssertEqual(page.day?.id, visits[2].id)
        await page.read(model, browser: browser); XCTAssertEqual(page.day?.id, visits[2].id); page.close()
        try await model.workspace.close()
    }

    func testOpeningAnotherLibraryAndComingBackKeepsItsWorksReadable() async throws {
        let works = base.appendingPathComponent("成片"), first = base.appendingPathComponent("First"), second = base.appendingPathComponent("Second")
        for index in 0..<3 { try writeTestPicture(works.appendingPathComponent("DSC_000\(index).jpg"), gray: 0.2 + CGFloat(index) * 0.2, date: "2026:11:18 09:0\(index):00") }
        let model = AppModel(); await model.activateWithFamily(first)
        let person = try await setFolder(works, model)
        let store = try await model.workspace.library(), id = try await firstWork(store, person)
        // The folder read empty: its works wait for a word from the person.
        for index in 0..<3 { try FileManager.default.moveItem(at: works.appendingPathComponent("DSC_000\(index).jpg"), to: base.appendingPathComponent("away\(index).jpg")) }
        await model.scanWorksFolders(people: [person])
        XCTAssertEqual(WorksFolderStatus.shared.held.count, 3)
        await model.activateWithFamily(second)
        XCTAssertTrue(WorksFolderStatus.shared.held.isEmpty, "nothing of the first library is shown in the second")
        for index in 0..<3 { try FileManager.default.moveItem(at: base.appendingPathComponent("away\(index).jpg"), to: works.appendingPathComponent("DSC_000\(index).jpg")) }
        await model.activate(first, mode: .existing)
        var opened = try await readable(model, id); XCTAssertTrue(opened, "read from its folder at once")
        await WorksFolderStatus.shared.firstLook?.value
        XCTAssertNotNil(WorksFolderStatus.shared.entry(person).scannedAt, "looked through once opened")
        XCTAssertNil(WorksFolderStatus.shared.entry(person).error)
        opened = try await readable(model, id); XCTAssertTrue(opened)
        try await model.workspace.close()
    }

    /// Exported again under its name, a work still stands for its species as soon as the folder has been looked through, and
    /// its picture is asked for anew.
    func testAWorkExportedAgainKeepsItsSpeciesAndIsShownAnew() async throws {
        let works = base.appendingPathComponent("成片"), file = works.appendingPathComponent("DSC_1.jpg"); try writeTestPicture(file, gray: 0.5, date: "2026:02:14 09:00:00")
        let model = AppModel(); await model.activateWithFamily(base.appendingPathComponent("Library"))
        let person = try await setFolder(works, model), store = try await model.workspace.library(), id = try await firstWork(store, person)
        var fields = TaxonFields(scientificName: "Mergus serrator"); fields.status = .accepted; fields.rank = .species
        let taxon = try await store.createTaxon(fields); _ = try await store.identifyPhotos([store.photoDetail(id: id).editToken], as: taxon.id, keepingOthers: false)
        await model.refresh()
        var page = try await store.personalLifeDex(personID: person); XCTAssertEqual(page.entries.first?.representativePhoto?.id, id)
        let before = PhotoContents.shared.key(id), content = try await store.photoContentKey(id: id)
        try writeTestPicture(file, gray: 0.8, date: "2026:02:14 09:00:00"); await model.scanWorksFolders(people: [person])
        page = try await store.personalLifeDex(personID: person)
        XCTAssertEqual(page.entries.first?.representativePhoto?.id, id, "without waiting for the next refresh"); XCTAssertEqual(page.entries.first?.state.discovery?.firstKnownOn, "2026-02-14")
        let after = try await store.photoContentKey(id: id); XCTAssertNotEqual(after, content); XCTAssertNotEqual(PhotoContents.shared.key(id), before)
        try await model.workspace.close()
    }

    func testARestoredBackupFindsItsWorksOnTheSameMac() async throws {
        let works = base.appendingPathComponent("成片"); try writeTestPicture(works.appendingPathComponent("DSC_1.jpg"), gray: 0.5, date: "2026:11:18 09:00:00")
        let model = AppModel(); await model.activateWithFamily(base.appendingPathComponent("Library"))
        let person = try await setFolder(works, model)
        let store = try await model.workspace.library(), id = try await firstWork(store, person)
        let backup = try await store.createBackup(at: base.appendingPathComponent("Backup"))
        model.createdBackup = backup; model.backupInspection = backup; model.maintenanceMessage = "已恢复到新文件夹，当前资料库不变。"
        model.restoredLibrary = try LibraryBackup.restore(backup, to: base.appendingPathComponent("Restored"))
        await model.openRestoredLibrary()
        XCTAssertEqual(model.snapshot?.root.lastPathComponent, "Restored")
        // 设置 is about the library now open: nothing of the one before, and no offer to open this one.
        XCTAssertNil(model.restoredLibrary); XCTAssertNil(model.createdBackup); XCTAssertNil(model.backupInspection); XCTAssertNil(model.maintenanceMessage)
        let opened = try await model.workspace.library(), check = try await opened.verifyLibrary()
        XCTAssertEqual(check.issueCount, 0)
        let found = try await readable(model, id); XCTAssertTrue(found)
        try await model.workspace.close()
    }

    /// Another folder chosen in 设置 while the first is being looked through: only the one chosen last counts. The first
    /// look is held inside its reading until the second is done, so no clock decides the order.
    func testAnotherFolderChosenDuringALookIsTheOnlyOneRead() async throws {
        let old = base.appendingPathComponent("旧"), new = base.appendingPathComponent("新")
        try writeTestPicture(old.appendingPathComponent("DSC_1000.jpg"), gray: 0.2, date: "2026:11:18 08:00:00"); try writeTestPicture(new.appendingPathComponent("DSC_5000.jpg"), gray: 0.5, date: "2026:12:02 09:00:00")
        let model = AppModel(); await model.activateWithFamily(base.appendingPathComponent("Library"))
        await WorksFolderStatus.shared.firstLook?.value
        let person = try XCTUnwrap(model.selectedPersonID), store = try await model.workspace.library()
        keys.append(AppModel.worksKey(library: model.snapshot?.manifest.libraryID, person: person))
        await model.setWorksFolder(old, for: person, scan: false)
        let gate = DispatchSemaphore(value: 0), reading = AsyncStream<Void>.makeStream()
        let first = Task { try await store.scanWorksFolder(personID: person) { _ in reading.continuation.yield(()); _ = gate.wait(timeout: .now() + 30) } }
        for await _ in reading.stream { break }
        await model.setWorksFolder(new, for: person)
        gate.signal(); reading.continuation.finish()
        do { _ = try await first.value; XCTFail("an answer about a folder no longer chosen") } catch { XCTAssertTrue(error is CancellationError) }
        let works = try await store.readyPhotos(personID: person)
        XCTAssertEqual(works.map(\.fields.originalFilename), ["DSC_5000.jpg"])
        let entry = WorksFolderStatus.shared.entry(person)
        XCTAssertEqual(entry.result?.added, 1); XCTAssertFalse(entry.scanning); XCTAssertNil(entry.error)
        try await model.workspace.close()
    }
}
