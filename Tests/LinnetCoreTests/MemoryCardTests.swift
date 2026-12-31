import Foundation
import XCTest
@testable import LinnetCore

/// A camera's card: what counts as one, and what on it is new.
final class MemoryCardTests: XCTestCase {
    private func shot(_ files: (String, Int64, String)...) -> MemoryCard.Shot {
        .init(files: files.map { .init(name: $0.0, size: $0.1, modified: Double(CaptureClock.seconds($0.2)!)) })
    }
    private func original(_ path: String, _ size: Int64, _ modified: String) -> OriginalsOnDisk.File { .init(path: path, size: size, modified: Double(CaptureClock.seconds(modified)!)) }

    /// Counted without opening anything, in whichever of the folders they lie.
    func testOnlyWhatIsNotInTheOriginalsFolderIsNew() {
        let day = "2026-12-20T09:00:00", there = [
            original("2026-12-20/DSC_1.NEF", 100, day),
            // Of the camera's last round of numbers, as large as every uncompressed RAW.
            original("2024-03-02/DSC_2.NEF", 100, "2024-03-02T09:00:00"),
            // On a disk that did not keep the file's own time; when it was taken is known.
            original("2026-12-20/DSC_4.NEF", 100, "2026-12-29T22:00:00"),
            // Another photo had its name.
            original("2026-12-20/DSC_6 2.NEF", 100, day),
            // In a folder of the person's own making, and under a name of their own.
            original("2026/公园/DSC_5.NEF", 100, day), original("20261220 公园/heron.NEF", 100, "2026-12-20T09:00:41"), original("DSC_7.NEF", 100, day)]
        func count(_ shots: [MemoryCard.Shot]) -> MemoryCard.Count { MemoryCard.count(shots, among: there, taken: ["2026-12-20/DSC_4.NEF": Double(CaptureClock.seconds(day)!)]) }
        for name in ["DSC_1", "DSC_4", "DSC_5", "DSC_6", "DSC_7"] { XCTAssertEqual(count([shot((name + ".NEF", 100, day))]), .init(new: 0, already: 1), name) }
        XCTAssertEqual(count([shot(("DSC_2.NEF", 100, "2026-12-20T10:00:00")), shot(("DSC_1.NEF", 101, day))]), .init(new: 2, already: 0))
        // One photo there stands for one of a burst.
        XCTAssertEqual(count([shot(("DSC_8.NEF", 100, "2026-12-20T09:00:41")), shot(("DSC_9.NEF", 100, "2026-12-20T09:00:41"))]), .init(new: 1, already: 1))
        // The next of a burst: as large, of the same second, and another photo.
        XCTAssertEqual(MemoryCard.count([shot(("DSC_0002.NEF", 100, day))], among: [original("20261220 公园/DSC_0001.NEF", 100, day)], taken: [:]), .init(new: 1, already: 0))
        // Known by its RAW: with that in, it is; with the JPEG alone, it is not.
        XCTAssertEqual(count([shot(("dsc_1.jpg", 9, day), ("dsc_1.nef", 100, "2026-12-20T19:00:00"))]), .init(new: 0, already: 1))
        XCTAssertEqual(MemoryCard.count([shot(("DSC_1.NEF", 100, day), ("DSC_1.JPG", 9, day))], among: [original("2026-12-20/DSC_1.JPG", 9, day)], taken: [:]), .init(new: 1, already: 0))
        XCTAssertEqual(count([]), .init(new: 0, already: 0)); XCTAssertEqual(MemoryCard.count([shot(("DSC_1.NEF", 100, day))], in: nil), .init(new: 1, already: 0), "no folder yet")
    }

    /// Finished photos brought in from a card lie in the works folder, not among the originals.
    func testFinishedPhotosAlreadyAddedAreNotNew() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let works = temp.url.appendingPathComponent("Works"), originals = temp.url.appendingPathComponent("Originals"), day = Date(timeIntervalSince1970: 1_798_000_000)
        for url in [works.appendingPathComponent("2026-12-20/DSC_1.jpg"), originals.appendingPathComponent("2026-12-20/DSC_2.NEF")] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data("finished".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: day], ofItemAtPath: url.path)
        }
        let shots = ["DSC_1.jpg", "DSC_2.NEF", "DSC_3.jpg"].map { MemoryCard.Shot(files: [.init(name: $0, size: 8, modified: day.timeIntervalSince1970)]) }
        XCTAssertEqual(MemoryCard.count(shots, in: originals, works: works), .init(new: 1, already: 2)); XCTAssertEqual(MemoryCard.count(shots, in: originals), .init(new: 2, already: 1))
        XCTAssertEqual(MemoryCard.count(shots, in: nil, works: works), .init(new: 2, already: 1), "no originals folder yet")
    }

    func testItsPhotosAreListedWithoutTheRest() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        for (name, content) in [("DCIM/100TEST/DSC_1.NEF", "raw"), ("DCIM/100TEST/DSC_1.JPG", "jpeg"), ("DCIM/101TEST/DSC_1.NEF", "another"), ("DCIM/100TEST/DSC_2.MOV", "film"),
                                ("DCIM/100TEST/DSC_3.NEF", ""), ("DCIM/100TEST/._DSC_1.NEF", "of the system"), ("Backup/DSC_9.NEF", "not the camera's")] {
            let url = temp.url.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(content.utf8).write(to: url)
        }
        let shots = try MemoryCard(id: "TEST", root: temp.url, name: "TEST").shots()
        XCTAssertEqual(Set(shots.map { Set($0.files.map(\.name)) }), [["DSC_1.NEF", "DSC_1.JPG"], ["DSC_1.NEF"]]); XCTAssertEqual(shots.count, 2)
        XCTAssertThrowsError(try MemoryCard(id: "GONE", root: temp.url.appendingPathComponent("gone"), name: "").shots(), "not read is not the same as empty")
        XCTAssertNil(MemoryCard(at: temp.url), "a folder on the Mac's own disk with a card's contents is no card")
    }
}
