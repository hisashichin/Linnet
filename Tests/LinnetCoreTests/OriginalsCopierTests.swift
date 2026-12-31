import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LinnetCore

final class OriginalsCopierTests: XCTestCase {
    private func picture(_ url: URL, make: String?, software: String?, date: String = "2026:12:07 08:00:00") throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 12, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        var tiff: [CFString: Any] = [:]
        if let make { tiff[kCGImagePropertyTIFFMake] = make; tiff[kCGImagePropertyTIFFModel] = "CAM" }
        if let software { tiff[kCGImagePropertyTIFFSoftware] = software }
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), [kCGImagePropertyTIFFDictionary: tiff, kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
    }

    func testDroppedPhotosAreSortedAndOriginalsCopiedByDayWithTheirSidecars() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("card/DCIM"), root = temp.url.appendingPathComponent("RAW")
        try FileManager.default.createDirectory(at: card, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 2048).write(to: card.appendingPathComponent("DSC_0001.NEF"))
        try Data("<x:xmpmeta/>".utf8).write(to: card.appendingPathComponent("DSC_0001.xmp"))
        try Data("acr".utf8).write(to: card.appendingPathComponent("DSC_0001.acr"))
        try picture(card.appendingPathComponent("DSC_0001.JPG"), make: "NIKON", software: "Ver.1.00")
        try picture(card.appendingPathComponent("DSC_0002.JPG"), make: "NIKON", software: "Ver.1.00")
        try picture(card.appendingPathComponent("edited.jpg"), make: "NIKON", software: "Adobe Lightroom Classic 14.0")
        try picture(card.appendingPathComponent("shared.jpg"), make: nil, software: nil)
        try Data("notes".utf8).write(to: card.appendingPathComponent("notes.txt"))

        let sorted = DroppedPhotos.sort([temp.url.appendingPathComponent("card")])
        XCTAssertEqual(sorted.raws.map(\.lastPathComponent), ["DSC_0001.NEF"])
        XCTAssertEqual(sorted.pairs.map(\.lastPathComponent), ["DSC_0001.JPG"], "the camera JPEG beside its RAW is the same shot")
        XCTAssertEqual(sorted.cameraPictures.map(\.lastPathComponent), ["DSC_0002.JPG"])
        XCTAssertEqual(Set(sorted.editedPictures.map(\.lastPathComponent)), ["edited.jpg", "shared.jpg"])
        XCTAssertEqual(sorted.others, 1); XCTAssertEqual(sorted.otherKinds, [".txt"], "what was left out can be named")

        // With no originals folder chosen yet the day folders are still worked out; a photo with no shooting time says so.
        try picture(card.appendingPathComponent("undated.JPG"), make: "NIKON", software: "Ver.1.00", date: "")
        let unplaced = OriginalsCopier.plan(DroppedPhotos.sort([card]).cameraPictures, into: nil)
        XCTAssertEqual(Set(unplaced.items.map(\.folder)).contains("2026-12-07"), true)
        XCTAssertEqual(unplaced.items.first { $0.name == "undated.JPG" }?.undated, true)
        XCTAssertEqual(unplaced.items.first { $0.name == "DSC_0002.JPG" }?.undated, false)
        try FileManager.default.removeItem(at: card.appendingPathComponent("undated.JPG"))

        let plan = OriginalsCopier.plan(sorted.originals + sorted.cameraPictures, into: root)
        XCTAssertEqual(plan.items.count, 3)
        XCTAssertEqual(Set(plan.items.filter { $0.source.pathExtension == "JPG" }.map(\.folder)), ["2026-12-07"], "by the day taken")
        let result = OriginalsCopier.copy(plan, into: root)
        XCTAssertEqual(result.copied, 3); XCTAssertEqual(result.failed, [])
        let rawFolder = plan.items.first { $0.source.pathExtension == "NEF" }!.folder
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(rawFolder + "/DSC_0001.xmp").path), "the sidecar goes with its RAW")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(rawFolder + "/DSC_0001.acr").path), "so does Lightroom's .acr")
        XCTAssertTrue(FileManager.default.fileExists(atPath: card.appendingPathComponent("DSC_0001.NEF").path), "the card is left as it was")

        // Again: everything is already there; a different file of the same name gets a number.
        XCTAssertEqual(OriginalsCopier.plan(sorted.originals + sorted.cameraPictures, into: root).alreadyIn, 3)
        try picture(temp.url.appendingPathComponent("other/DSC_0002.JPG"), make: "NIKON", software: "Ver.1.00", date: "2026:12:07 09:30:00")
        let other = OriginalsCopier.plan([temp.url.appendingPathComponent("other/DSC_0002.JPG")], into: root)
        XCTAssertEqual(other.items.first?.name, "DSC_0002 2.JPG")

        // Asked to stop before the first file: nothing is copied, nothing is left behind.
        let stopped = OriginalsCopier.copy(other, into: root) { _ in } isCancelled: { true }
        XCTAssertTrue(stopped.stopped); XCTAssertEqual(stopped.copied, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("2026-12-07/DSC_0002 2.JPG").path))
    }

    /// A RAW and the camera JPEG of the same name are one shot: the same day folder, and numbered together when either
    /// meets another shot's file of that name (two bodies the same day, or a counter that wrapped).
    func testARawAndItsCameraJpegAreNumberedAndFiledTogether() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("card"), root = temp.url.appendingPathComponent("RAW")
        // Another body's DSC_0001 already that day.
        try picture(root.appendingPathComponent("2026-12-07/DSC_0001.NEF"), make: "NIKON", software: "Z8", date: "2026:12:07 07:00:00")
        try picture(card.appendingPathComponent("DSC_0001.NEF"), make: "NIKON", software: "Zf", date: "2026:12:07 08:00:00")
        try picture(card.appendingPathComponent("DSC_0001.JPG"), make: "NIKON", software: "Zf", date: "2026:12:07 08:00:00")
        try Data("<x:xmpmeta/>".utf8).write(to: card.appendingPathComponent("DSC_0001.xmp"))
        let plan = OriginalsCopier.plan([card.appendingPathComponent("DSC_0001.NEF"), card.appendingPathComponent("DSC_0001.JPG")], into: root)
        XCTAssertEqual(Set(plan.items.map { $0.folder + "/" + $0.name }), ["2026-12-07/DSC_0001 2.NEF", "2026-12-07/DSC_0001 2.JPG"])
        XCTAssertEqual(OriginalsCopier.copy(plan, into: root).copied, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("2026-12-07/DSC_0001 2.xmp").path), "the sidecar takes the number too")
        let again = OriginalsCopier.plan([card.appendingPathComponent("DSC_0001.NEF"), card.appendingPathComponent("DSC_0001.JPG")], into: root)
        XCTAssertTrue(again.isEmpty, "copied again from the card: there already, under its number"); XCTAssertEqual(again.alreadyIn, 2)
        // A third body's DSC_0001 that day still gets the next number.
        try picture(temp.url.appendingPathComponent("third/DSC_0001.NEF"), make: "NIKON", software: "Z6", date: "2026:12:07 09:00:00")
        XCTAssertEqual(OriginalsCopier.plan([temp.url.appendingPathComponent("third/DSC_0001.NEF")], into: root).items.map(\.name), ["DSC_0001 3.NEF"])
    }

    /// A Canon RAW and a phone's picture are both called IMG_0007: two photos, though one name. Only what was taken in the
    /// same second is the RAW's own JPEG.
    func testAPhonesPictureOfARawsNameIsAPhotoOfItsOwn() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("card"), root = temp.url.appendingPathComponent("RAW"), day = root.appendingPathComponent("2026-12-07")
        try picture(day.appendingPathComponent("IMG_0007.CR2"), make: "Canon", software: nil, date: "2026:12:07 08:00:00")
        try picture(day.appendingPathComponent("IMG_0007.JPG"), make: "Canon", software: nil, date: "2026:12:07 08:00:01")
        try picture(day.appendingPathComponent("IMG_0007.HEIC"), make: "Apple", software: "27.1", date: "2026:12:07 11:20:00")
        try picture(day.appendingPathComponent("IMG_0008.CR2"), make: "Canon", software: nil, date: "2026:12:07 08:05:00")
        try picture(day.appendingPathComponent("IMG_0008.jpg"), make: "Canon", software: "Adobe Lightroom Classic 14.0", date: "2026:12:07 11:30:00")
        XCTAssertEqual(try OriginalScanner.scan(root).map(\.path), ["2026-12-07/IMG_0007.CR2", "2026-12-07/IMG_0008.CR2", "2026-12-07/IMG_0007.HEIC"], "an export is still no original")

        // The cache lists it too, now and at the next look, which finds nothing new.
        let cache = OriginalsCache(root: root, directory: temp.url.appendingPathComponent("cache"))
        let first = try await cache.rescan(); XCTAssertEqual(first.count, 3)
        let changed = await cache.look(); XCTAssertFalse(changed)
        let reopened = await OriginalsCache(root: root, directory: temp.url.appendingPathComponent("cache")).photos(); XCTAssertEqual(reopened.count, 3)

        // Dropped together: the phone's picture is no pair, and takes a number so that it does not lie beside the RAW.
        for (name, make, date) in [("IMG_0007.CR2", "Canon", "2026:12:09 08:00:00"), ("IMG_0007.JPG", "Canon", "2026:12:09 08:00:00"), ("IMG_0007.HEIC", "Apple", "2026:12:09 11:20:00")] {
            try picture(card.appendingPathComponent(name), make: make, software: nil, date: date)
        }
        let sorted = DroppedPhotos.sort([card])
        XCTAssertEqual(sorted.pairs.map(\.lastPathComponent), ["IMG_0007.JPG"]); XCTAssertEqual(sorted.cameraPictures.map(\.lastPathComponent), ["IMG_0007.HEIC"])
        let plan = OriginalsCopier.plan(sorted.raws + sorted.pairs + sorted.cameraPictures, into: root)
        XCTAssertEqual(Set(plan.items.map(\.name)), ["IMG_0007.CR2", "IMG_0007.JPG", "IMG_0007 2.HEIC"])
        XCTAssertEqual(OriginalsCopier.copy(plan, into: root).copied, 3)
        XCTAssertTrue(OriginalsCopier.plan(sorted.raws + sorted.pairs + sorted.cameraPictures, into: root).isEmpty, "added again: all there")
        // Brought in on its own later, beside a RAW already there: the same.
        try picture(card.appendingPathComponent("later/IMG_0008.HEIC"), make: "Apple", software: "27.1", date: "2026:12:07 15:00:00")
        XCTAssertEqual(OriginalsCopier.plan([card.appendingPathComponent("later/IMG_0008.HEIC")], into: root).items.map(\.name), ["IMG_0008 2.HEIC"])
    }

    /// One shooting day for the whole group: a RAW whose date cannot be read goes where its JPEG says.
    func testTheGroupTakesTheDayAnyOfItNames() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("card"), root = temp.url.appendingPathComponent("RAW")
        try FileManager.default.createDirectory(at: card, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 2048).write(to: card.appendingPathComponent("DSC_0009.NEF"))
        try picture(card.appendingPathComponent("DSC_0009.JPG"), make: "NIKON", software: "Ver.1.00", date: "2026:12:07 08:00:00")
        let plan = OriginalsCopier.plan([card.appendingPathComponent("DSC_0009.NEF"), card.appendingPathComponent("DSC_0009.JPG")], into: root)
        XCTAssertEqual(Set(plan.items.map(\.folder)), ["2026-12-07"])
        XCTAssertTrue(plan.items.allSatisfy { !$0.undated })
    }

    /// The RAW already there (same content): only the JPEG is copied, under the same name, beside it. A sidecar of a
    /// name whose RAW is not there belongs to another shot: the new RAW is numbered rather than taking it over.
    func testAPartlyCopiedGroupJoinsItselfAndAStraySidecarIsNotAdopted() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("card"), root = temp.url.appendingPathComponent("RAW")
        try picture(card.appendingPathComponent("DSC_0002.NEF"), make: "NIKON", software: "Zf", date: "2026:12:07 08:00:00")
        try picture(card.appendingPathComponent("DSC_0002.JPG"), make: "NIKON", software: "Zf", date: "2026:12:07 08:00:00")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("2026-12-07"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: card.appendingPathComponent("DSC_0002.NEF"), to: root.appendingPathComponent("2026-12-07/DSC_0002.NEF"))
        let partial = OriginalsCopier.plan([card.appendingPathComponent("DSC_0002.NEF"), card.appendingPathComponent("DSC_0002.JPG")], into: root)
        XCTAssertEqual(partial.alreadyIn, 1); XCTAssertEqual(partial.items.map(\.name), ["DSC_0002.JPG"])

        try picture(card.appendingPathComponent("DSC_0003.NEF"), make: "NIKON", software: "Zf", date: "2026:12:07 08:01:00")
        try Data("<x:xmpmeta xmp:Rating='5'/>".utf8).write(to: root.appendingPathComponent("2026-12-07/DSC_0003.xmp"))
        let stray = OriginalsCopier.plan([card.appendingPathComponent("DSC_0003.NEF")], into: root)
        XCTAssertEqual(stray.items.map(\.name), ["DSC_0003 2.NEF"], "another shot's stars are not taken over")
    }

    private func text(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(text.utf8).write(to: url)
    }
    private func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }

    /// A sidecar that could not be copied is said, and the next time brings it alone; one edited since in the folder stays.
    func testASidecarLeftBehindIsSaidAndBroughtNextTime() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("card"), root = temp.url.appendingPathComponent("RAW"), day = root.appendingPathComponent("2026-12-07")
        try picture(card.appendingPathComponent("DSC_0001.NEF"), make: "NIKON", software: "Zf"); try text("four stars", card.appendingPathComponent("DSC_0001.xmp"))
        try picture(card.appendingPathComponent("DSC_0002.NEF"), make: "NIKON", software: "Zf2")
        let files = ["DSC_0001.NEF", "DSC_0002.NEF"].map(card.appendingPathComponent), away = temp.url.appendingPathComponent("away.xmp")
        let plan = OriginalsCopier.plan(files, into: root)
        try FileManager.default.moveItem(at: card.appendingPathComponent("DSC_0001.xmp"), to: away)
        var result = OriginalsCopier.copy(plan, into: root)
        XCTAssertEqual(result.copied, 2, "the photos are there"); XCTAssertEqual(result.failed, []); XCTAssertEqual(result.sidecarsFailed, ["DSC_0001.xmp"])
        // Its RAW without a sidecar is no failure: DSC_0002 never had one.
        try FileManager.default.moveItem(at: away, to: card.appendingPathComponent("DSC_0001.xmp"))
        let next = OriginalsCopier.plan(files, into: root)
        XCTAssertEqual(next.items, []); XCTAssertEqual(next.alreadyIn, 2); XCTAssertEqual(next.sidecars.map(\.name), ["DSC_0001.xmp"]); XCTAssertFalse(next.isEmpty)
        result = OriginalsCopier.copy(next, into: root)
        XCTAssertEqual(result.copied, 0); XCTAssertEqual(result.sidecarsBrought, ["DSC_0001.xmp"]); XCTAssertEqual(result.sidecarsFailed, [])
        XCTAssertEqual(read(day.appendingPathComponent("DSC_0001.xmp")), "four stars")
        // Edited in the folder since (Lightroom, or stars given here): left alone, and nothing more to do.
        try text("five stars", day.appendingPathComponent("DSC_0001.xmp"))
        XCTAssertTrue(OriginalsCopier.plan(files, into: root).isEmpty)
        XCTAssertEqual(read(day.appendingPathComponent("DSC_0001.xmp")), "five stars")
    }

    /// Folders of the person's own count like the app's: what lies in them, under any name, is not added a second time.
    func testAPhotoInAnyFolderOfTheOriginalsIsThereAlready() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let manager = FileManager.default, card = temp.url.appendingPathComponent("card"), root = temp.url.appendingPathComponent("RAW")
        func shoot(_ name: String, _ kinds: [String], minute: Int) throws { for kind in kinds { try picture(card.appendingPathComponent(name + "." + kind), make: "NIKON", software: "Zf " + name + kind, date: String(format: "2026:12:07 08:%02d:00", minute)) } }
        func keep(_ name: String, as path: String) throws {
            let target = root.appendingPathComponent(path); try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: card.appendingPathComponent(name), to: target)
        }
        for (minute, name) in ["DSC_0001", "DSC_0002", "DSC_0003", "DSC_0004", "DSC_0005", "DSC_0006"].enumerated() { try shoot(name, ["NEF", "JPG"], minute: minute) }
        try text("four stars", card.appendingPathComponent("DSC_0002.xmp"))
        try keep("DSC_0001.NEF", as: "20261207 公园/DSC_0001.NEF"); try keep("DSC_0001.JPG", as: "20261207 公园/DSC_0001.JPG")
        try keep("DSC_0002.NEF", as: "2026/鹭/heron.NEF")
        try keep("DSC_0003.NEF", as: "DSC_0003.NEF")
        // Not among the originals as the app reads them.
        try keep("DSC_0004.NEF", as: ".old/DSC_0004.NEF"); try keep("DSC_0004.NEF", as: "照片图库.photoslibrary/originals/DSC_0004.NEF")
        // As large and of the same name, and another photo.
        var other = try Data(contentsOf: card.appendingPathComponent("DSC_0005.NEF")); other[other.count - 1] ^= 1
        try manager.createDirectory(at: root.appendingPathComponent("20251207 公园"), withIntermediateDirectories: true); try other.write(to: root.appendingPathComponent("20251207 公园/DSC_0005.NEF"))

        let sorted = DroppedPhotos.sort([card]), files = sorted.originals + sorted.cameraPictures, before = try manager.subpathsOfDirectory(atPath: root.path)
        let plan = OriginalsCopier.plan(files, into: root)
        XCTAssertEqual(Set(plan.items.map { $0.folder + "/" + $0.name }), Set(["DSC_0004", "DSC_0005", "DSC_0006"].flatMap { ["2026-12-07/\($0).NEF", "2026-12-07/\($0).JPG"] }))
        XCTAssertEqual(Set(plan.present.map { $0.folder + "/" + $0.name }), ["20261207 公园/DSC_0001.NEF", "20261207 公园/DSC_0001.JPG", "2026/鹭/heron.NEF", "/DSC_0003.NEF"])
        XCTAssertEqual(plan.withoutRaw.map(\.lastPathComponent).sorted(), ["DSC_0002.JPG", "DSC_0003.JPG"], "nothing is put beside a RAW the person placed, and it is said")
        XCTAssertEqual(plan.sidecars.map { $0.folder + "/" + $0.name }, ["2026/鹭/heron.xmp"], "but its stars are")
        // Planned again (a clock put right), what was compared is not read again.
        for name in ["DSC_0001.NEF", "DSC_0002.NEF"] { try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: card.appendingPathComponent(name).path) }
        XCTAssertEqual(OriginalsCopier.plan(files, into: root, known: plan.facts, found: plan.found), plan)
        for name in ["DSC_0001.NEF", "DSC_0002.NEF"] { try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: card.appendingPathComponent(name).path) }

        let result = OriginalsCopier.copy(plan, into: root)
        XCTAssertEqual(result.copied, 6); XCTAssertEqual(result.failed, []); XCTAssertEqual(read(root.appendingPathComponent("2026/鹭/heron.xmp")), "four stars")
        XCTAssertEqual(Set(try manager.subpathsOfDirectory(atPath: root.path)).subtracting(before).filter { !$0.hasPrefix("2026-12-07") }, ["2026/鹭/heron.xmp"])
        XCTAssertTrue(OriginalsCopier.plan(files, into: root).isEmpty, "added again: all there")
        // Taken from its own place in the folder, a photo is there already, and stays.
        let inside = [root.appendingPathComponent("20261207 公园/DSC_0001.NEF")], own = OriginalsCopier.plan(inside, into: root)
        XCTAssertTrue(own.isEmpty); XCTAssertEqual(own.alreadyIn, 1)
        XCTAssertEqual(OriginalsCopier.copy(own, into: root, moving: SourcePlaces(destination: root), trash: { _ in XCTFail("thrown away") }).presentGone, [])
        XCTAssertTrue(manager.fileExists(atPath: inside[0].path))
    }

    func testANumberedGroupGetsItsMissingPartsUnderItsNumber() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("card"), root = temp.url.appendingPathComponent("RAW"), day = root.appendingPathComponent("2026-12-07")
        try picture(day.appendingPathComponent("DSC_0001.NEF"), make: "NIKON", software: "Z8")
        for ext in ["NEF", "JPG"] { try picture(card.appendingPathComponent("DSC_0001." + ext), make: "NIKON", software: "Zf") }
        try text("settings", card.appendingPathComponent("DSC_0001.xmp"))
        let files = ["DSC_0001.NEF", "DSC_0001.JPG"].map(card.appendingPathComponent), manager = FileManager.default
        XCTAssertEqual(OriginalsCopier.copy(OriginalsCopier.plan(files, into: root), into: root).copied, 2)
        for name in ["DSC_0001 2.JPG", "DSC_0001 2.xmp"] { try manager.removeItem(at: day.appendingPathComponent(name)) }
        let rest = OriginalsCopier.plan(files, into: root)
        XCTAssertEqual(rest.items.map(\.name), ["DSC_0001 2.JPG"]); XCTAssertEqual(rest.sidecars.map(\.name), ["DSC_0001 2.xmp"]); XCTAssertEqual(rest.alreadyIn, 1)
        // The other body's file taken out of the way: the group is still known by its number.
        try manager.removeItem(at: day.appendingPathComponent("DSC_0001.NEF"))
        XCTAssertEqual(OriginalsCopier.plan(files, into: root).items.map(\.name), ["DSC_0001 2.JPG"])
        // The camera JPEG in the folder rated or edited since: its RAW says it is the same shot, so nothing is copied beside it.
        try picture(day.appendingPathComponent("DSC_0001 2.JPG"), make: "NIKON", software: "Adobe Lightroom"); try text("edited", day.appendingPathComponent("DSC_0001 2.xmp"))
        let edited = OriginalsCopier.plan(files, into: root); XCTAssertTrue(edited.isEmpty); XCTAssertEqual(edited.alreadyIn, 2)
    }

    /// The same shot chosen twice in one go (the card and a copy of it) is copied once.
    func testTheSameShotFromTwoPlacesIsCopiedOnce() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("card/DSC_0001.NEF"), backup = temp.url.appendingPathComponent("backup/DSC_0001.NEF"), other = temp.url.appendingPathComponent("card2/DSC_0001.NEF")
        try picture(card, make: "NIKON", software: "Zf"); try picture(other, make: "NIKON", software: "Z8 another body")
        try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true); try FileManager.default.copyItem(at: card, to: backup)
        let plan = OriginalsCopier.plan([card, other, backup], into: temp.url.appendingPathComponent("RAW"))
        XCTAssertEqual(plan.items.map(\.name), ["DSC_0001.NEF", "DSC_0001 2.NEF"]); XCTAssertEqual(plan.alreadyIn, 1)
    }

    /// Given up while the files are read, it ends there: a full card would go on being read for minutes.
    func testReadingACardCanBeGivenUp() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("card"), root = temp.url.appendingPathComponent("RAW"), file = card.appendingPathComponent("DSC_0001.NEF")
        try picture(file, make: "NIKON", software: "Zf"); _ = OriginalsCopier.copy(OriginalsCopier.plan([file], into: root), into: root)
        XCTAssertEqual(DroppedPhotos.sort([card]).raws.count, 1); XCTAssertEqual(DroppedPhotos.sort([card], isCancelled: { true }).raws, [])
        XCTAssertEqual(OriginalsCopier.plan([file], into: root).alreadyIn, 1); let left = OriginalsCopier.plan([file], into: root, isCancelled: { true })
        XCTAssertEqual(left.alreadyIn, 0); XCTAssertTrue(left.isEmpty)
    }

    /// A photo protected in the camera is a locked file on the Mac: it is copied all the same, and its copy is locked too.
    func testAPhotoProtectedInTheCameraIsCopied() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("DSC_0001.NEF"), root = temp.url.appendingPathComponent("RAW"), copy = root.appendingPathComponent("2026-12-07/DSC_0001.NEF")
        try picture(card, make: "NIKON", software: "Zf")
        let manager = FileManager.default; try manager.setAttributes([.immutable: true], ofItemAtPath: card.path)
        defer { for url in [card, copy] { try? manager.setAttributes([.immutable: false], ofItemAtPath: url.path) } }
        let result = OriginalsCopier.copy(OriginalsCopier.plan([card], into: root), into: root)
        XCTAssertEqual(result.copied, 1); XCTAssertEqual(result.failed, [])
        XCTAssertEqual(try manager.attributesOfItem(atPath: copy.path)[.immutable] as? Bool, true)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: copy.deletingLastPathComponent().path), ["DSC_0001.NEF"])
    }

    /// What would be missed on an emptied card is told apart from files that are nothing to keep.
    func testVideosUnsupportedRawsAndEmptyFilesAreNamed() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        for name in ["DSC_0001.MP4", "SDIM0001.X3F", "P0001.ORI", "MISC.DAT"] { try text("x", temp.url.appendingPathComponent(name)) }
        for name in ["DSC_0002.NEF", "DSC_0003.JPG"] { try text("", temp.url.appendingPathComponent(name)) }
        try picture(temp.url.appendingPathComponent("DSC_0004.NEF"), make: "NIKON", software: nil)
        let sorted = DroppedPhotos.sort([temp.url])
        XCTAssertEqual(sorted.videos.map(\.lastPathComponent), ["DSC_0001.MP4"])
        XCTAssertEqual(Set(sorted.unsupported.map(\.lastPathComponent)), ["SDIM0001.X3F", "P0001.ORI"])
        XCTAssertEqual(Set(sorted.empty.map(\.lastPathComponent)), ["DSC_0002.NEF", "DSC_0003.JPG"], "nothing in them to copy")
        XCTAssertEqual(sorted.raws.map(\.lastPathComponent), ["DSC_0004.NEF"]); XCTAssertEqual(sorted.cameraPictures, []); XCTAssertEqual(sorted.editedPictures, [])
        XCTAssertEqual(sorted.others, 1); XCTAssertEqual(sorted.otherKinds, [".dat"])
    }

    /// The camera's own picture is told from one a program exported by how it is signed.
    func testAPictureAProgramExportedIsNoOriginal() {
        func own(_ software: String?, make: String? = "NIKON CORPORATION") -> Bool {
            var tiff: [CFString: Any] = [:]; tiff[kCGImagePropertyTIFFMake] = make; tiff[kCGImagePropertyTIFFSoftware] = software
            return OriginalScanner.cameraWritten(tiff)
        }
        for camera in [nil, "NIKON Z 8 Ver.02.10", "Digital Camera X-T5 Ver4.10", "Version1.0", "ILCE-7M5 v1.00", "26.2", "HDR+ 1.0.781", "Firmware Version 1.0.1"] { XCTAssertTrue(own(camera), camera ?? "unsigned") }
        for program in ["NX Studio 1.9.0 W", "Digital Photo Professional", "RawTherapee 5.12", "darktable 5.2.0", "GIMP 3.0.8", "Photos 11.1", "Topaz Photo AI 4.0", "ON1 Photo RAW 2026", "Adobe Lightroom 15.0 (Macintosh)"] { XCTAssertFalse(own(program), program) }
        XCTAssertFalse(own("26.2", make: nil), "no camera named")
    }

    /// Each photo left behind says why, so it can be told and tried again.
    func testAFailedCopySaysWhy() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("DSC_0001.NEF"), folder = temp.url.appendingPathComponent("RAW/2026-12-07")
        try picture(card, make: "NIKON", software: "Zf"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func reason(_ error: Error) -> PhotoCopyFailure.Reason { PhotoCopyFailure.reason(error, source: card, folder: folder) }
        XCTAssertEqual(reason(CocoaError(.fileWriteOutOfSpace)), .noSpace)
        XCTAssertEqual(reason(NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])), .noSpace)
        XCTAssertEqual(reason(NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))), .unreadable)
        XCTAssertEqual(reason(CocoaError(.fileWriteUnknown)), .other)
        let plan = OriginalsCopier.plan([card], into: temp.url.appendingPathComponent("RAW")), root = temp.url.appendingPathComponent("RAW")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        XCTAssertEqual(OriginalsCopier.copy(plan, into: root).failures.map(\.reason), [.folderNotWritable])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: card.path)
        XCTAssertEqual(OriginalsCopier.copy(plan, into: root).failures.map(\.reason), [.unreadable])
        try FileManager.default.removeItem(at: card)
        XCTAssertEqual(OriginalsCopier.copy(plan, into: root).failures, [.init(source: card, name: "DSC_0001.NEF", reason: .sourceGone)])
        XCTAssertGreaterThan(try XCTUnwrap(OriginalsCopier.available(at: root.appendingPathComponent("not/there/yet"))), 0)
    }

    /// Copying never touches a file that came to stand at the copy's place meanwhile, and leaves nothing half done.
    func testAFileThatAppearedMeanwhileIsLeftAlone() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let card = temp.url.appendingPathComponent("DSC_0001.NEF"), root = temp.url.appendingPathComponent("RAW"), there = root.appendingPathComponent("2026-12-07/DSC_0001.NEF")
        try picture(card, make: "NIKON", software: "Zf")
        let plan = OriginalsCopier.plan([card], into: root); try text("someone else's", there)
        let result = OriginalsCopier.copy(plan, into: root)
        XCTAssertEqual(result.copied, 0); XCTAssertEqual(result.failed, ["DSC_0001.NEF"]); XCTAssertEqual(read(there), "someone else's")
        // The photo gone from the card: said, with nothing left in the folder.
        try FileManager.default.removeItem(at: there); try FileManager.default.removeItem(at: card)
        XCTAssertEqual(OriginalsCopier.copy(plan, into: root).failed, ["DSC_0001.NEF"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: there.deletingLastPathComponent().path), [])
    }
}
