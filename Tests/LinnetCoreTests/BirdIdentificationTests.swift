import CoreGraphics
import Foundation
import XCTest
@testable import LinnetCore

final class BirdIdentificationTests: XCTestCase {
    private let labels = ["kingfisher", "egret", "reefegret", "robin"].enumerated().map {
        BirdSpeciesLabel(index: $0.offset, ebirdCode: $0.element, scientificName: "Avis " + $0.element, englishName: $0.element, category: "species")
    }

    func testHybridsAreNeverOffered() throws {
        let mixed = [BirdSpeciesLabel(index: 0, ebirdCode: "x1", scientificName: "Corvus corone x cornix", englishName: "Hybrid", category: "hybrid"),
                     BirdSpeciesLabel(index: 1, ebirdCode: "a", scientificName: "Corvus corone", englishName: "Crow", category: "species")]
        XCTAssertEqual(try BirdCandidateRanker.rank(probabilities: [0.9, 0.1], labels: mixed).map(\.label.ebirdCode), ["a"])
    }

    func testOutingRecordLiftsAPlausibleCandidateButKeepsTheModelScore() throws {
        let ranked = try BirdCandidateRanker.rank(probabilities: [0.01, 0.2, 0.7, 0.09], labels: labels, outing: ["egret"])
        XCTAssertEqual(ranked.map(\.label.ebirdCode).prefix(2), ["egret", "reefegret"])
        XCTAssertEqual(ranked[0].score, 0.2, accuracy: 0.0001)
        XCTAssertTrue(ranked[0].recordedOnOuting); XCTAssertFalse(ranked[1].recordedOnOuting)
    }

    func testConfidentUnrecordedSpeciesStaysFirstSoAMissedRecordIsVisible() throws {
        let ranked = try BirdCandidateRanker.rank(probabilities: [0.995, 0.004, 0.001, 0], labels: labels, outing: ["egret"])
        XCTAssertEqual(ranked[0].label.ebirdCode, "kingfisher")
    }

    func testRegionListLimitsCandidatesButNeverDropsARecordedSpecies() throws {
        let ranked = try BirdCandidateRanker.rank(probabilities: [0.1, 0.2, 0.6, 0.1], labels: labels, region: BirdRegion(code: "JP", local: ["egret"], national: []), outing: ["robin"])
        XCTAssertEqual(Set(ranked.map(\.label.ebirdCode)), ["egret", "robin"])
        let fallback = try BirdCandidateRanker.rank(probabilities: [0.1, 0.2, 0.6, 0.1], labels: labels, region: BirdRegion(code: "JP", local: ["unknown"], national: []))
        XCTAssertEqual(fallback.first?.label.ebirdCode, "reefegret")
    }

    func testMismatchedOutputIsRejected() {
        XCTAssertThrowsError(try BirdCandidateRanker.rank(probabilities: [1], labels: labels))
    }

    func testHighScoreDoesNotMakeAnotherAnimalABird() {
        XCTAssertEqual(BirdCandidateRanker.presence(.init(birdConfidence: 0, otherAnimal: "mammal", otherConfidence: 0.7), topScore: 0.98), .probablyNotBird("mammal"))
        XCTAssertEqual(BirdCandidateRanker.presence(.init(birdConfidence: 0.8, otherAnimal: "mammal", otherConfidence: 0.3), topScore: 0.98), .likely)
        XCTAssertEqual(BirdCandidateRanker.presence(.init(birdConfidence: 0), topScore: 0.96), .unsure)
        XCTAssertEqual(BirdCandidateRanker.presence(.init(birdConfidence: 0.9), topScore: 0.3), .unsure)
    }

    func testSpeciesListMustBeCompleteOrderedAndUnique() {
        XCTAssertNoThrow(try BirdModelPackage.validate(labels, classCount: 4))
        XCTAssertThrowsError(try BirdModelPackage.validate(labels, classCount: 5))
        XCTAssertThrowsError(try BirdModelPackage.validate(labels.reversed(), classCount: 4))
        XCTAssertThrowsError(try BirdModelPackage.validate([labels[0], BirdSpeciesLabel(index: 1, ebirdCode: "kingfisher", scientificName: "A", englishName: "A", category: "species")], classCount: 2))
        XCTAssertThrowsError(try BirdModelPackage(directory: TestFolder.url.appendingPathComponent(UUID().uuidString)))
    }

    func testSoftmaxIsStableForLargeLogits() {
        let values = BirdCandidateRanker.softmax([1000, 999, -1000])
        XCTAssertEqual(values.reduce(0, +), 1, accuracy: 0.0001); XCTAssertGreaterThan(values[0], values[1])
    }

    func testSearchStartsAtTheFocusedSubjectAndStaysInsideTheImage() {
        let size = CGSize(width: 6048, height: 4032)
        let focus = CameraFocusArea(imageSize: size, center: CGPoint(x: 100, y: 100), size: CGSize(width: 250, height: 250), cameraReportedFocus: true)
        let near = CGRect(x: 60, y: 60, width: 200, height: 200), far = CGRect(x: 3000, y: 1000, width: 1500, height: 1500)
        let areas = BirdIdentifier.searchAreas(subjects: [far, near], focus: focus, size: size)
        XCTAssertTrue(areas[0].contains(CGPoint(x: 160, y: 160))); XCTAssertLessThan(areas[0].width, 400)
        XCTAssertTrue(areas.allSatisfy { CGRect(origin: .zero, size: size).contains($0) })
        XCTAssertEqual(BirdIdentifier.searchAreas(subjects: [], focus: nil, size: size), [CGRect(origin: .zero, size: size)])
    }

    /// The smallest place looked at is as large a part of a small picture as of a large one.
    func testTheSmallestPlaceLookedAtFollowsThePicture() {
        func side(_ width: CGFloat, _ bird: CGFloat) -> CGFloat {
            BirdIdentifier.searchAreas(subjects: [CGRect(x: width / 2, y: width / 3, width: bird, height: bird)], focus: nil, size: CGSize(width: width, height: width / 3 * 2))[0].width
        }
        XCTAssertEqual(side(6048, 60), 320); XCTAssertEqual(side(8256, 60), 320, "no larger than it was"); XCTAssertEqual(side(2048, 20), 108, accuracy: 1); XCTAssertEqual(side(1200, 20), 96, "a few pixels say nothing")
        XCTAssertEqual(side(6048, 1000), 1250, accuracy: 2, "a bird larger than that is what counts")
    }

    /// The second look is at the bird with as much again around it, in the shape the desk shows it, and stays in the picture.
    func testTheCloserLookIsAtTheBirdItself() {
        let bounds = CGRect(x: 0, y: 0, width: 6048, height: 4032), bird = CGRect(x: 3000, y: 2000, width: 100, height: 100)
        let view = BirdIdentifier.closer(bird, place: bounds, in: bounds)
        XCTAssertEqual(view.height, 200, accuracy: 1); XCTAssertEqual(view.width, 320, accuracy: 1); XCTAssertEqual(view.midX, bird.midX, accuracy: 1); XCTAssertEqual(view.midY, bird.midY, accuracy: 1)
        XCTAssertTrue(bounds.contains(BirdIdentifier.closer(CGRect(x: 0, y: 3950, width: 300, height: 82), place: bounds, in: bounds)))
        // No bird told apart: the place the first look found.
        let place = CGRect(x: 1000, y: 1000, width: 400, height: 400); XCTAssertTrue(BirdIdentifier.closer(nil, place: place, in: bounds).contains(place))
    }

    func testFocusAreaIsReadFromANikonMakerNote() throws {
        let area = try XCTUnwrap(CameraFocusReader.parse(Self.nef(x: 2856, y: 1901, focus: 1)))
        XCTAssertEqual(area.imageSize, CGSize(width: 6048, height: 4032)); XCTAssertEqual(area.center, CGPoint(x: 2856, y: 1901))
        XCTAssertEqual(area.size, CGSize(width: 250, height: 248)); XCTAssertTrue(area.cameraReportedFocus)
        XCTAssertFalse(try XCTUnwrap(CameraFocusReader.parse(Self.nef(x: 10, y: 10, focus: 0))).cameraReportedFocus)
    }

    /// With the camera on its side the picture is turned to be looked at, and the place it focused on with it.
    func testAPictureTakenWithTheCameraOnItsSideStands() throws {
        let area = try XCTUnwrap(CameraFocusReader.parse(Self.nef(x: 2903, y: 2080, focus: 1, turn: 8)))
        XCTAssertEqual(area.imageSize, CGSize(width: 4032, height: 6048)); XCTAssertEqual(area.center, CGPoint(x: 2080, y: 3145)); XCTAssertEqual(area.size, CGSize(width: 248, height: 250))
        XCTAssertEqual(CameraFocusReader.parse(Self.nef(x: 2903, y: 2080, focus: 1, turn: 6))?.center, CGPoint(x: 1952, y: 2903))
        XCTAssertEqual(CameraFocusReader.parse(Self.nef(x: 2903, y: 2080, focus: 1, turn: 3))?.center, CGPoint(x: 3145, y: 1952))

        let folder = TestFolder.url.appendingPathComponent("Turn-" + UUID().uuidString), file = folder.appendingPathComponent("A.JPG"); defer { try? FileManager.default.removeItem(at: folder) }
        try JPEGFixture.write(file, orientation: 8)
        XCTAssertEqual(BirdIdentifier.turn(of: file), 8); XCTAssertNil(BirdIdentifier.turn(of: folder.appendingPathComponent("none.NEF")))
        let shown = try XCTUnwrap(BirdIdentifier.load(file)); XCTAssertEqual([shown.width, shown.height], [48, 64])

        // A cut made in the picture lying down holds the same part of it standing.
        let cut = CoverCrop(x: 0.1, y: 0.2, width: 0.3, height: 0.4, aspect: 1.5), left = cut.turned(8), right = cut.turned(6)
        near([left.x, left.y, left.width, left.height, left.aspect], [0.2, 0.6, 0.4, 0.3, 1 / 1.5]); near([right.x, right.y, right.width, right.height], [0.4, 0.1, 0.4, 0.3])
        let raw = folder.appendingPathComponent("B.NEF"); try JPEGFixture.write(raw, orientation: 8)
        XCTAssertEqual(cut.standing(in: raw), left); XCTAssertEqual(left.standing(in: raw), left, "made standing"); XCTAssertEqual(cut.standing(in: file), cut, "a JPEG always stood")
    }
    private func near(_ a: [Double], _ b: [Double], line: UInt = #line) {
        XCTAssertTrue(a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= 1e-9 }, "\(a) \(b)", line: line)
    }

    func testUnfamiliarOrTruncatedFocusDataIsNotGuessed() {
        XCTAssertNil(CameraFocusReader.parse(Self.nef(x: 0, y: 0, focus: 0)))
        XCTAssertNil(CameraFocusReader.parse(Self.nef(x: 7000, y: 100, focus: 1)))
        XCTAssertNil(CameraFocusReader.parse(Self.nef(x: 10, y: 10, focus: 1, version: "0300")))
        let full = Self.nef(x: 2856, y: 1901, focus: 1)
        for length in stride(from: 0, to: full.count, by: 3) { XCTAssertNil(CameraFocusReader.parse(Array(full.prefix(length)))) }
        XCTAssertNil(CameraFocusReader.parse([UInt8](repeating: 0xFF, count: 4096)))
    }

    /// The other makers' notes, in their own files and in a JPEG straight from the camera.
    func testFocusAreaIsReadFromSonyCanonAndFujifilm() throws {
        // Sony: the picture's size and the place; the frame's size when there was one.
        let sony = Self.photo("SONY", Self.note([(0x2027, 3, [7008, 4672, 5200, 1400]), (0x2037, 3, [745, 594, 257])], title: "SONY DSC \0\0\0"))
        let a = try XCTUnwrap(CameraFocusReader.parse(sony)); XCTAssertEqual(a.imageSize, CGSize(width: 7008, height: 4672)); XCTAssertEqual(a.center, CGPoint(x: 5200, y: 1400)); XCTAssertEqual(a.size, CGSize(width: 745, height: 594)); XCTAssertTrue(a.cameraReportedFocus)
        XCTAssertEqual(CameraFocusReader.parse(Self.jpeg(sony)), a, "straight from the camera")
        XCTAssertEqual(CameraFocusReader.parse(Self.photo("SONY", Self.note([(0x2027, 3, [7008, 4672, 5200, 1400])])))?.center, a.center, "earlier ones name no frame")
        XCTAssertNil(CameraFocusReader.parse(Self.photo("SONY", Self.note([(0x2027, 3, [7008, 4672, 3504, 2336]), (0x2037, 3, [0, 0, 0])]))), "no frame: the middle says nothing")
        XCTAssertNil(CameraFocusReader.parse(Self.photo("SONY", Self.note([(0x0102, 4, [1])]))))
        XCTAssertNil(CameraFocusReader.parse(Self.photo("SONY", Self.note([(0x2027, 3, [60000, 300, 5200, 140])]))), "no picture's size")

        // Canon: from the middle, upwards. The areas in focus, else the only one a mirrorless camera followed the subject with.
        func areas(_ used: Int, _ places: [(x: Int, y: Int)], focused: Int) -> [Int] { [(10 + places.count * 4) * 2, 2, places.count, used, 6960, 4640, 6960, 4640] + places.map { _ in 200 } + places.map { _ in 100 } + places.map(\.x) + places.map(\.y) + [focused, 0] }
        let three = [(x: -900, y: 0), (x: 1500, y: 400), (x: 1700, y: 400)], canon = Self.note([(0x0026, 3, areas(3, three, focused: 0b110))])
        let b = try XCTUnwrap(CameraFocusReader.parse(Self.photo("Canon", canon))); XCTAssertEqual(b.center, CGPoint(x: 5080, y: 1920)); XCTAssertEqual(b.size, CGSize(width: 400, height: 100)); XCTAssertTrue(b.cameraReportedFocus)
        XCTAssertEqual(CameraFocusReader.parse(Self.photo("Canon", canon, turn: 8))?.center, CGPoint(x: 1920, y: 6960 - 5080), "turned with the picture")
        let one = Self.note([(0x0026, 3, areas(1, three, focused: 0))]); XCTAssertEqual(CameraFocusReader.parse(Self.photo("Canon", one))?.center, CGPoint(x: 2580, y: 2320))
        XCTAssertNil(CameraFocusReader.parse(Self.photo("Canon", Self.note([(0x0026, 3, areas(3, three, focused: 0))]))), "none in focus, none to tell from the others")
        XCTAssertNil(CameraFocusReader.parse(Self.photo("Canon", Self.note([(0x0026, 3, [12] + areas(3, three, focused: 0b110).dropFirst())]))), "saved again by an editor, the list is not where it was")
        // CR3: the same in boxes, the note a file of its own.
        func box(_ name: String, _ content: [UInt8]) -> [UInt8] { Self.be32(content.count + 8) + Array(name.utf8) + content }
        let facts = Self.le([0x4949, 42, 8, 0, 1]) + Self.entry(0x010F, 2, 6, 26) + Self.le([0, 0]) + Array("Canon\0".utf8)
        let own = [UInt8](repeating: 7, count: 16) + box("CMT1", facts) + box("CMT2", Self.le([0x4949, 42, 8, 0, 0, 0, 0])) + box("CMT3", Self.le([0x4949, 42, 8, 0]) + Self.note([(0x0026, 3, areas(3, three, focused: 0b110))])(8))
        let raw = box("ftyp", Array("crx ".utf8)) + box("moov", box("uuid", own)); XCTAssertEqual(CameraFocusReader.parse(raw), b)

        // Fujifilm: in the pixels of the JPEG the note is in; places in it are counted from the note itself.
        let fuji = Self.photo("FUJIFILM", { _ in Array("FUJIFILM".utf8) + Self.le([12, 0]) + Self.note([(0x1023, 3, [3000, 900]), (0x1301, 3, [0])])(12) }, size: (4416, 2944))
        let c = try XCTUnwrap(CameraFocusReader.parse(Self.jpeg(fuji))); XCTAssertEqual(c.imageSize, CGSize(width: 4416, height: 2944)); XCTAssertEqual(c.center, CGPoint(x: 3000, y: 900)); XCTAssertTrue(c.cameraReportedFocus)
        var raf = Array("FUJIFILMCCD-RAW ".utf8) + [UInt8](repeating: 0, count: 68) + Self.be32(100) + [UInt8](repeating: 0, count: 12); raf += Self.jpeg(fuji); XCTAssertEqual(CameraFocusReader.parse(raf), c)

        // Cut short or made up, none of them is guessed at.
        for whole in [sony, Self.jpeg(sony), Self.photo("Canon", canon), raw, raf] { for length in stride(from: 0, to: whole.count - 1, by: 7) { _ = CameraFocusReader.parse(Array(whole.prefix(length))) } }
        for (index, _) in raw.enumerated() where index % 5 == 0 { var broken = raw; broken[index] = 0xFF; _ = CameraFocusReader.parse(broken) }
        XCTAssertNil(CameraFocusReader.parse(Self.photo("Panasonic", canon)))
    }

    /// A picture in another shape than the camera counted in is cut from the middle of it.
    func testTheFocusPointFollowsThePicturesShape() {
        let focus = CameraFocusArea(imageSize: CGSize(width: 6000, height: 4000), center: CGPoint(x: 1500, y: 1000), size: CGSize(width: 300, height: 300), cameraReportedFocus: true)
        XCTAssertEqual(focus.fitted(CGSize(width: 3000, height: 2000)).center, CGPoint(x: 750, y: 500)); XCTAssertEqual(focus.fitted(CGSize(width: 3000, height: 2000)).size.width, 150)
        XCTAssertEqual(focus.fitted(CGSize(width: 6000, height: 3000)).center, CGPoint(x: 1500, y: 500), "16:9 and the like: above and below are gone")
        XCTAssertEqual(focus.fitted(CGSize(width: 4000, height: 4000)).center, CGPoint(x: 500, y: 1000))
    }

    private static func le(_ words: [Int]) -> [UInt8] { words.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8 & 0xFF)] } }
    private static func be32(_ value: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(value >> $0 & 0xFF) } }
    private static func entry(_ tag: Int, _ type: Int, _ count: Int, _ value: Int) -> [UInt8] { le([tag, type, count, 0, value & 0xFFFF, value >> 16]) }
    /// A maker's directory of short lists, to stand `at` this place of what its offsets are counted from.
    private static func note(_ entries: [(tag: Int, type: Int, values: [Int])], title: String = "") -> (Int) -> [UInt8] {
        { at in
            var directory = le([entries.count]), values: [UInt8] = []; let after = at + title.utf8.count + 2 + entries.count * 12 + 4
            for item in entries {
                let bytes = item.type == 4 ? item.values.flatMap { le([$0 & 0xFFFF, $0 >> 16]) } : le(item.values.map { $0 & 0xFFFF })
                if bytes.count <= 4 { directory += le([item.tag, item.type, item.values.count, 0]) + bytes + [UInt8](repeating: 0, count: 4 - bytes.count) } else { directory += entry(item.tag, item.type, item.values.count, after + values.count); values += bytes }
            }
            return Array(title.utf8) + directory + [0, 0, 0, 0] + values
        }
    }
    /// A photo's details around a maker's note.
    private static func photo(_ make: String, _ note: (Int) -> [UInt8], turn: Int = 1, size: (Int, Int) = (6000, 4000)) -> [UInt8] {
        let name = Array(make.utf8) + [UInt8](repeating: 0, count: 12 - make.utf8.count), exif = 8 + 2 + 36 + 4 + name.count, start = exif + 2 + 36 + 4, maker = note(start)
        return le([0x4949, 42, 8, 0]) + le([3]) + entry(0x010F, 2, name.count, 50) + entry(0x0112, 3, 1, turn) + entry(0x8769, 4, 1, exif) + [0, 0, 0, 0] + name
            + le([3]) + entry(0x927C, 7, maker.count, start) + entry(0xA002, 4, 1, size.0) + entry(0xA003, 4, 1, size.1) + [0, 0, 0, 0] + maker
    }
    private static func jpeg(_ details: [UInt8]) -> [UInt8] {
        let length = details.count + 8; return [0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)] + Array("Exif\0\0".utf8) + details + [0xFF, 0xD9] + [UInt8](repeating: 0, count: 12)
    }

    /// Optional: LINNET_BIRD_MODEL names a prepared model folder, LINNET_BIRD_PHOTOS a folder to read.
    func testInstalledModelIdentifiesLocalPhotos() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["LINNET_BIRD_MODEL"], let photos = environment["LINNET_BIRD_PHOTOS"] else { throw XCTSkip("No local bird model configured.") }
        let identifier = try BirdIdentifier(package: BirdModelPackage(directory: URL(fileURLWithPath: path)))
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: photos), includingPropertiesForKeys: nil)
            .filter { ["jpg", "nef"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let result = try await identifier.identify(file)
            XCTAssertFalse(result.candidates.isEmpty)
            print("BIRDID", file.lastPathComponent, result.candidates[0].label.scientificName, String(format: "%.3f", result.candidates[0].score), result.presence)
        }
    }

    private static func nef(x: UInt16, y: UInt16, focus: UInt8, version: String = "0401", turn: UInt32 = 1) -> [UInt8] {
        func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
        func le32(_ v: UInt32) -> [UInt8] { le16(UInt16(v & 0xFFFF)) + le16(UInt16(v >> 16)) }
        func entry(_ tag: UInt16, _ type: UInt16, _ count: UInt32, _ value: UInt32) -> [UInt8] { le16(tag) + le16(type) + le32(count) + le32(value) }
        var info = [UInt8](repeating: 0, count: 80)
        info.replaceSubrange(0..<4, with: Array(version.utf8))
        for (offset, value) in [(62, 6048), (64, 4032), (66, x), (68, y), (70, 250), (72, 248)] as [(Int, UInt16)] { info.replaceSubrange(offset..<offset + 2, with: le16(value)) }
        info[74] = focus
        let maker = Array("Nikon\0".utf8) + [2, 0x11, 0, 0] + [0x49, 0x49] + le16(42) + le32(8) + le16(1) + entry(0x00B7, 7, UInt32(info.count), 26) + le32(0) + info
        let header: [UInt8] = [0x49, 0x49] + le16(42) + le32(8)
        let ifd0 = le16(2) + entry(0x0112, 3, 1, turn) + entry(0x8769, 4, 1, 38) + le32(0)
        let exif = le16(1) + entry(0x927C, 7, UInt32(maker.count), 56) + le32(0)
        return header + ifd0 + exif + maker
    }
}
