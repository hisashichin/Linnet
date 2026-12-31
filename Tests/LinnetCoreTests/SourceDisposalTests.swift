import Foundation
import XCTest
@testable import LinnetCore

/// 移动 instead of 复制: what leaves the place it came from, when, and what never does.
final class SourceDisposalTests: XCTestCase {
    private let manager = FileManager.default
    private func text(_ text: String, _ url: URL) throws {
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(text.utf8).write(to: url)
    }
    private func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }
    private func names(_ url: URL) -> Set<String> { Set((try? manager.contentsOfDirectory(atPath: url.path)) ?? []) }
    /// A Trash of the test's own.
    private func bin(_ temp: TemporaryDirectory) throws -> (url: URL, put: SourceDisposal.Trash) {
        let url = temp.url.appendingPathComponent("Trash"); try manager.createDirectory(at: url, withIntermediateDirectories: true)
        return (url, { try FileManager.default.moveItem(at: $0, to: url.appendingPathComponent($0.lastPathComponent)) })
    }
    private func day(_ root: URL) throws -> URL { root.appendingPathComponent(try XCTUnwrap(try manager.contentsOfDirectory(atPath: root.path).first)) }

    func testOnTheSameDiskAShotChangesItsPlaceWhole() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let from = temp.url.appendingPathComponent("下载"), root = temp.url.appendingPathComponent("原片"), trash = try bin(temp)
        for (name, content) in [("DSC_1.NEF", "raw"), ("DSC_1.JPG", "jpeg"), ("DSC_1.xmp", "stars"), ("DSC_2.NEF", "two"), ("notes.txt", "notes")] { try text(content, from.appendingPathComponent(name)) }
        try manager.setAttributes([.immutable: true], ofItemAtPath: from.appendingPathComponent("DSC_2.NEF").path)
        let places = SourcePlaces(destination: root)
        let files = ["DSC_1.NEF", "DSC_1.JPG", "DSC_2.NEF"].map(from.appendingPathComponent)
        XCTAssertEqual(places.disposals(of: files), [.sameDisk])
        let inode = try manager.attributesOfItem(atPath: files[0].path)[.systemFileNumber] as? Int
        let result = OriginalsCopier.copy(OriginalsCopier.plan(files, into: root), into: root, moving: places, trash: trash.put)
        let there = try day(root); defer { try? manager.setAttributes([.immutable: false], ofItemAtPath: there.appendingPathComponent("DSC_2.NEF").path) }
        XCTAssertEqual(result.copied, 3); XCTAssertEqual(Set(result.sourcesGone), Set(files)); XCTAssertEqual(result.failed, []); XCTAssertEqual(result.sidecarsFailed, [])
        XCTAssertFalse(result.usedTrash); XCTAssertEqual(names(from), ["notes.txt"], "what was not added stays"); XCTAssertEqual(names(trash.url), [])
        XCTAssertEqual(names(there), ["DSC_1.NEF", "DSC_1.JPG", "DSC_1.xmp", "DSC_2.NEF"]); XCTAssertEqual(read(there.appendingPathComponent("DSC_1.xmp")), "stars")
        XCTAssertEqual(try manager.attributesOfItem(atPath: there.appendingPathComponent("DSC_1.NEF").path)[.systemFileNumber] as? Int, inode, "the very file, not a copy")
        XCTAssertEqual(try manager.attributesOfItem(atPath: there.appendingPathComponent("DSC_2.NEF").path)[.immutable] as? Bool, true, "protected in the camera, and still")
    }

    /// A card with its lock on is a card like any other: it is said when it can be taken out.
    func testALockedCardIsStillACard() {
        XCTAssertEqual(SourcePlaces.fixed(isCard: true, isReadOnly: true), .card); XCTAssertEqual(SourcePlaces.fixed(isCard: true, isReadOnly: false), .card)
        XCTAssertEqual(SourcePlaces.fixed(isCard: false, isReadOnly: true), .readOnly); XCTAssertNil(SourcePlaces.fixed(isCard: false, isReadOnly: false))
        XCTAssertFalse(SourceDisposal.card.canMove)
    }

    func testFromAnotherDiskTheSourceGoesToTheTrashOnceItsCopyHoldsTheSame() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let from = temp.url.appendingPathComponent("disk"), root = temp.url.appendingPathComponent("原片"), trash = try bin(temp)
        for (name, content) in [("DSC_1.NEF", "raw"), ("DSC_1.xmp", "stars"), ("DSC_2.NEF", "two"), ("DSC_2.xmp", "locked away")] { try text(content, from.appendingPathComponent(name)) }
        // Settings that cannot be read stay, and their RAW with them: added again, both are still together.
        let shut = from.appendingPathComponent("DSC_2.xmp"); try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: shut.path)
        let files = ["DSC_1.NEF", "DSC_2.NEF"].map(from.appendingPathComponent), places = SourcePlaces(destination: nil)
        XCTAssertEqual(places.disposals(of: files), [.trash], "nothing is known to be on the same disk")
        let result = OriginalsCopier.copy(OriginalsCopier.plan(files, into: root), into: root, moving: places, trash: trash.put)
        XCTAssertEqual(result.copied, 2); XCTAssertEqual(result.sourcesGone, [files[0]]); XCTAssertEqual(result.sidecarsFailed, ["DSC_2.xmp"])
        XCTAssertTrue(result.usedTrash); XCTAssertEqual(names(from), ["DSC_2.NEF", "DSC_2.xmp"]); XCTAssertEqual(names(trash.url), ["DSC_1.NEF", "DSC_1.xmp"])
        XCTAssertEqual(names(try day(root)), ["DSC_1.NEF", "DSC_1.xmp", "DSC_2.NEF"])
    }

    /// Stopped by force while moving, a RAW is never parted from its settings: on its own disk they go ahead of it, and the
    /// next time it follows them under its own name; to another disk's Trash the photo goes last, so what is left is found
    /// again. (Until 1.2.9 every other forced stop left a RAW without its stars, for good.)
    func testARawIsNotPartedFromItsSettingsWhenTheAppIsStopped() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let from = temp.url.appendingPathComponent("下载"), root = temp.url.appendingPathComponent("原片"), trash = try bin(temp)
        let raw = from.appendingPathComponent("DSC_1.NEF"), other = from.appendingPathComponent("DSC_2.NEF")
        for (name, content) in [("DSC_1.NEF", "raw"), ("DSC_1.xmp", "stars"), ("DSC_2.NEF", "two"), ("DSC_2.xmp", "its own")] { try text(content, from.appendingPathComponent(name)) }
        let folder = root.appendingPathComponent(try XCTUnwrap(OriginalsCopier.plan([raw], into: root).items.first).folder)
        // Stopped after the settings had gone ahead. What waits under the other name is another shot's.
        try text("stars", folder.appendingPathComponent("DSC_1.xmp")); try text("somebody else's", folder.appendingPathComponent("DSC_2.xmp"))
        let result = OriginalsCopier.copy(OriginalsCopier.plan([raw, other], into: root), into: root, moving: SourcePlaces(destination: root), trash: trash.put)
        XCTAssertEqual(result.copied, 2); XCTAssertEqual(result.sidecarsFailed, []); XCTAssertEqual(names(from), []); XCTAssertEqual(names(trash.url), [])
        XCTAssertEqual(names(folder), ["DSC_1.NEF", "DSC_1.xmp", "DSC_2.xmp", "DSC_2 2.NEF", "DSC_2 2.xmp"])
        XCTAssertEqual(read(folder.appendingPathComponent("DSC_2.xmp")), "somebody else's"); XCTAssertEqual(read(folder.appendingPathComponent("DSC_2 2.xmp")), "its own")

        // To a Trash: the photo last. Stopped before it, the next time finds it in the folder already and finishes.
        let card = temp.url.appendingPathComponent("disk"), third = card.appendingPathComponent("DSC_3.NEF"); try text("three", third); try text("five stars", card.appendingPathComponent("DSC_3.xmp"))
        let stopped: SourceDisposal.Trash = { url in if url.pathExtension == "NEF" { throw CocoaError(.userCancelled) }; try trash.put(url) }
        XCTAssertEqual(OriginalsCopier.copy(OriginalsCopier.plan([third], into: root), into: root, moving: SourcePlaces(destination: nil), trash: stopped).sourcesGone, [])
        XCTAssertEqual(names(card), ["DSC_3.NEF"]); XCTAssertEqual(read(folder.appendingPathComponent("DSC_3.xmp")), "five stars")
        let again = OriginalsCopier.copy(OriginalsCopier.plan([third], into: root), into: root, moving: SourcePlaces(destination: nil), trash: trash.put)
        XCTAssertEqual(again.copied, 0); XCTAssertEqual(again.presentGone, [third]); XCTAssertEqual(names(card), [])
    }

    /// On its own disk too: settings that cannot be brought keep their RAW with them, and a RAW that cannot be brought does
    /// not leave its settings behind in the folder, where they would be taken for another's.
    func testOnTheSameDiskARawAndItsSettingsStayTogetherWhenOneCannotBeBrought() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let from = temp.url.appendingPathComponent("下载"), root = temp.url.appendingPathComponent("原片"), trash = try bin(temp), places = SourcePlaces(destination: root)
        for (name, content) in [("DSC_1.NEF", "raw"), ("DSC_1.xmp", "locked away"), ("DSC_2.NEF", "two"), ("DSC_2.xmp", "stars")] { try text(content, from.appendingPathComponent(name)) }
        let files = ["DSC_1.NEF", "DSC_2.NEF"].map(from.appendingPathComponent), plan = OriginalsCopier.plan(files, into: root), folder = root.appendingPathComponent(try XCTUnwrap(plan.items.first).folder)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: from.appendingPathComponent("DSC_1.xmp").path)
        try text("came meanwhile", folder.appendingPathComponent("DSC_2.NEF"))
        let result = OriginalsCopier.copy(plan, into: root, moving: places, trash: trash.put)
        XCTAssertEqual(result.copied, 1); XCTAssertEqual(result.sidecarsFailed, ["DSC_1.xmp"]); XCTAssertEqual(result.failures.map(\.reason), [.nameTaken]); XCTAssertEqual(result.sourcesGone, [])
        XCTAssertEqual(names(from), ["DSC_1.NEF", "DSC_1.xmp", "DSC_2.NEF", "DSC_2.xmp"]); XCTAssertEqual(names(folder), ["DSC_1.NEF", "DSC_2.NEF"]); XCTAssertEqual(read(folder.appendingPathComponent("DSC_2.NEF")), "came meanwhile")
    }

    func testASourceThatCannotBeThrownAwayStaysAndItsCopyCounts() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let file = temp.url.appendingPathComponent("disk/DSC_1.NEF"), root = temp.url.appendingPathComponent("原片"); try text("raw", file)
        let result = OriginalsCopier.copy(OriginalsCopier.plan([file], into: root), into: root, moving: SourcePlaces(destination: nil), trash: { _ in throw CocoaError(.featureUnsupported) })
        XCTAssertEqual(result.copied, 1); XCTAssertEqual(result.failed, []); XCTAssertEqual(result.sourcesGone, []); XCTAssertEqual(read(file), "raw")
        // Not asked to move: nothing leaves.
        let other = temp.url.appendingPathComponent("disk/DSC_2.NEF"); try text("two", other)
        XCTAssertEqual(OriginalsCopier.copy(OriginalsCopier.plan([other], into: root), into: root).sourcesGone, []); XCTAssertEqual(read(other), "two")
    }

    /// Those added before have their source put away too, but only what the folder holds just the same.
    func testPhotosAddedBeforeLeaveOnlyWhenTheFolderHoldsTheSame() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let from = temp.url.appendingPathComponent("下载"), root = temp.url.appendingPathComponent("原片"), trash = try bin(temp), places = SourcePlaces(destination: root)
        for name in ["DSC_1.NEF", "DSC_1.xmp", "DSC_2.NEF", "DSC_2.xmp"] { try text(name, from.appendingPathComponent(name)) }
        let files = ["DSC_1.NEF", "DSC_2.NEF"].map(from.appendingPathComponent)
        XCTAssertEqual(OriginalsCopier.copy(OriginalsCopier.plan(files, into: root), into: root).copied, 2)
        try text("edited since", from.appendingPathComponent("DSC_2.xmp")); try text("new", from.appendingPathComponent("DSC_3.NEF"))
        let plan = OriginalsCopier.plan(files + [from.appendingPathComponent("DSC_3.NEF")], into: root); XCTAssertEqual(plan.alreadyIn, 2)
        let result = OriginalsCopier.copy(plan, into: root, moving: places, trash: trash.put)
        XCTAssertEqual(result.presentGone, [files[0]]); XCTAssertEqual(names(trash.url), ["DSC_1.NEF", "DSC_1.xmp"])
        XCTAssertEqual(names(from), ["DSC_2.NEF", "DSC_2.xmp"], "its settings are the only ones of their kind")
        XCTAssertEqual(read(from.appendingPathComponent("DSC_2.xmp")), "edited since")
        // Stopped: what is in its folder has left, the rest is where it was.
        let more = ["DSC_4.NEF", "DSC_5.NEF"].map(from.appendingPathComponent); for file in more { try text(file.lastPathComponent, file) }
        let asked = Counter()
        let stopped = OriginalsCopier.copy(OriginalsCopier.plan(more, into: root), into: root, moving: places, trash: trash.put, isCancelled: { asked.next() > 1 })
        XCTAssertTrue(stopped.stopped); XCTAssertEqual(stopped.sourcesGone, [more[0]]); XCTAssertEqual(names(from), ["DSC_2.NEF", "DSC_2.xmp", "DSC_5.NEF"])
    }
    private final class Counter: @unchecked Sendable { private var value = 0; func next() -> Int { value += 1; return value } }

    /// Files in the app's own folders are only copied, so adding a photo folder to itself or to another can empty nothing.
    func testFilesInAPhotoFolderAreNeverTakenOutOfIt() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let root = temp.url.appendingPathComponent("原片"), file = root.appendingPathComponent("old/DSC_1.NEF"), beside = temp.url.appendingPathComponent("原片 2/DSC_1.NEF"); try text("raw", file); try text("raw", beside)
        let places = SourcePlaces(destination: root, keeping: [root])
        XCTAssertEqual(places.disposal(of: file), .photoFolder); XCTAssertFalse(places.disposal(of: file).canMove); XCTAssertEqual(places.disposal(of: beside), .sameDisk, "a folder whose name only starts the same")
        // Added to its own folder, it is there already; from another member's, it is copied.
        let itself = OriginalsCopier.plan([file], into: root); XCTAssertEqual(itself.items, []); XCTAssertEqual(itself.alreadyIn, 1)
        XCTAssertEqual(OriginalsCopier.copy(itself, into: root, moving: places, trash: { _ in XCTFail("thrown away") }).presentGone, []); XCTAssertEqual(read(file), "raw")
        let others = temp.url.appendingPathComponent("别人的原片"), theirs = others.appendingPathComponent("old/DSC_2.NEF"); try text("theirs", theirs)
        let result = OriginalsCopier.copy(OriginalsCopier.plan([theirs], into: root), into: root, moving: SourcePlaces(destination: root, keeping: [root, others]), trash: { _ in XCTFail("thrown away") })
        XCTAssertEqual(result.copied, 1); XCTAssertEqual(read(theirs), "theirs")
        // Nor is a file its own copy.
        XCTAssertFalse(SourceRemoval.discard(file, keptAs: file, trash: { _ in XCTFail("thrown away") }))
        // A name that was taken meanwhile is left alone, and so is the file that wanted it.
        try text("another", temp.url.appendingPathComponent("taken.NEF"))
        XCTAssertThrowsError(try SourceRemoval.relocate(file, to: temp.url.appendingPathComponent("taken.NEF"))); XCTAssertEqual(read(temp.url.appendingPathComponent("taken.NEF")), "another"); XCTAssertEqual(read(file), "raw")
    }

    func testWorksAreMovedAndThoseTheLibraryHasLeaveOnlyWhileItsFileStands() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let works = temp.url.appendingPathComponent("成片"), from = temp.url.appendingPathComponent("导出"), trash = try bin(temp)
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library")), person = try await store.snapshot().people[0].id
        let first = works.appendingPathComponent("2026-11-18/a.jpg"), second = works.appendingPathComponent("2026-11-18/b.jpg")
        try JPEGFixture.write(first, color: 40, date: "2026:11:18 09:00:00"); try JPEGFixture.write(second, color: 60, date: "2026:11:18 10:00:00")
        await store.setWorksFolders([person: works]); _ = try await store.scanWorksFolder(personID: person)
        try JPEGFixture.write(from.appendingPathComponent("new.jpg"), color: 99, date: "2026:12:01 08:00:00")
        try manager.copyItem(at: first, to: from.appendingPathComponent("a again.jpg")); try manager.copyItem(at: second, to: from.appendingPathComponent("b again.jpg")); try manager.removeItem(at: second)
        let plan = try await store.planWorksFolderCopy([from]); XCTAssertEqual(plan.files.count, 1); XCTAssertEqual(plan.alreadyIn, 2)
        let places = SourcePlaces(destination: works, keeping: [works])
        let result = try await store.copyIntoWorksFolder(plan.files.map(\.url), present: plan.present.map(\.url), personID: person, moving: places, trash: trash.put)
        XCTAssertEqual(result.copied, ["2026-12-01/new.jpg"]); XCTAssertEqual(result.sourcesGone.map(\.lastPathComponent), ["new.jpg"]); XCTAssertEqual(result.presentGone.map(\.lastPathComponent), ["a again.jpg"])
        XCTAssertEqual(names(from), ["b again.jpg"], "the library's own file is gone: this one may be the last"); XCTAssertEqual(names(trash.url), ["a again.jpg"])
        try await store.close()
    }

    /// eBird's download in its two forms goes together; another download stays.
    func testAChecklistFileLeavesWithTheOtherFormOfTheSameDownload() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let trash = try bin(temp), content = { (url: URL) in ImportCanonical.hash(try CSVReader.read(url)) }
        func zip(_ csv: String, _ name: String, in folder: URL) throws -> URL {
            let source = temp.url.appendingPathComponent("zipping-" + name); try text(csv, source.appendingPathComponent("MyEBirdData.csv"))
            let target = folder.appendingPathComponent(name), tool = Process(); try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); tool.currentDirectoryURL = source; tool.arguments = ["-q", target.path, "MyEBirdData.csv"]; try tool.run(); tool.waitUntilExit(); return target
        }
        // Dropped as a zip that was unpacked into its folder: both go, last month's download does not.
        let a = temp.url.appendingPathComponent("a"), one = try zip("new,1", "ebird_2.zip", in: a), old = try zip("old,1", "ebird_1.zip", in: a)
        try text("new,1", a.appendingPathComponent("ebird_2/MyEBirdData.csv")); try text("x", a.appendingPathComponent("photo.jpg"))
        XCTAssertEqual(ChecklistDownload.otherForms(of: one, content: try content(one)).map(\.lastPathComponent), ["ebird_2"])
        XCTAssertTrue(ChecklistDownload.discard(one, content: try content(one), trash: trash.put))
        XCTAssertEqual(names(a), ["ebird_1.zip", "photo.jpg"]); XCTAssertEqual(names(trash.url), ["ebird_2.zip", "ebird_2"]); XCTAssertNotNil(try? CSVReader.read(old))
        // The unpacked file: its zip goes with it, and its folder when nothing else is in it.
        let b = temp.url.appendingPathComponent("b"); _ = try zip("b,1", "ebird_3.zip", in: b); let csv = b.appendingPathComponent("ebird_3/MyEBirdData.csv"); try text("b,1", csv)
        XCTAssertTrue(ChecklistDownload.discard(csv, content: try content(csv), trash: trash.put)); XCTAssertEqual(names(b), [])
        // Unpacked right beside its zip, among other things: only the two.
        let c = temp.url.appendingPathComponent("c"), loose = c.appendingPathComponent("MyEBirdData.csv"); _ = try zip("c,1", "ebird_4.zip", in: c); try text("c,1", loose); try text("x", c.appendingPathComponent("letter.txt"))
        try? manager.removeItem(at: trash.url.appendingPathComponent("MyEBirdData.csv"))
        XCTAssertTrue(ChecklistDownload.discard(loose, content: try content(loose), trash: trash.put)); XCTAssertEqual(names(c), ["letter.txt"])
        // Changed since it was read: it stays.
        let d = temp.url.appendingPathComponent("d/MyEBirdData.csv"); try text("d,1", d); let was = try content(d); try text("d,2", d)
        XCTAssertFalse(ChecklistDownload.discard(d, content: was, trash: { _ in XCTFail("thrown away") })); XCTAssertEqual(read(d), "d,2")
    }
}
