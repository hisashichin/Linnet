import CoreGraphics
import Foundation
import XCTest
@testable import NatureAtlasCore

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

    func testFocusAreaIsReadFromANikonMakerNote() throws {
        let area = try XCTUnwrap(NikonFocusReader.parse(Self.nef(x: 2856, y: 1901, focus: 1)))
        XCTAssertEqual(area.imageSize, CGSize(width: 6048, height: 4032)); XCTAssertEqual(area.center, CGPoint(x: 2856, y: 1901))
        XCTAssertEqual(area.size, CGSize(width: 250, height: 248)); XCTAssertTrue(area.cameraReportedFocus)
        XCTAssertFalse(try XCTUnwrap(NikonFocusReader.parse(Self.nef(x: 10, y: 10, focus: 0))).cameraReportedFocus)
    }

    /// With the camera on its side the picture is turned to be looked at, and the place it focused on with it.
    func testAPictureTakenWithTheCameraOnItsSideStands() throws {
        let area = try XCTUnwrap(NikonFocusReader.parse(Self.nef(x: 2903, y: 2080, focus: 1, turn: 8)))
        XCTAssertEqual(area.imageSize, CGSize(width: 4032, height: 6048)); XCTAssertEqual(area.center, CGPoint(x: 2080, y: 3145)); XCTAssertEqual(area.size, CGSize(width: 248, height: 250))
        XCTAssertEqual(NikonFocusReader.parse(Self.nef(x: 2903, y: 2080, focus: 1, turn: 6))?.center, CGPoint(x: 1952, y: 2903))
        XCTAssertEqual(NikonFocusReader.parse(Self.nef(x: 2903, y: 2080, focus: 1, turn: 3))?.center, CGPoint(x: 3145, y: 1952))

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
        XCTAssertNil(NikonFocusReader.parse(Self.nef(x: 0, y: 0, focus: 0)))
        XCTAssertNil(NikonFocusReader.parse(Self.nef(x: 7000, y: 100, focus: 1)))
        XCTAssertNil(NikonFocusReader.parse(Self.nef(x: 10, y: 10, focus: 1, version: "0300")))
        let full = Self.nef(x: 2856, y: 1901, focus: 1)
        for length in stride(from: 0, to: full.count, by: 3) { XCTAssertNil(NikonFocusReader.parse(Array(full.prefix(length)))) }
        XCTAssertNil(NikonFocusReader.parse([UInt8](repeating: 0xFF, count: 4096)))
    }

    /// Optional: NATURE_ATLAS_BIRD_MODEL names a prepared model folder, NATURE_ATLAS_BIRD_PHOTOS a folder to read.
    func testInstalledModelIdentifiesLocalPhotos() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["NATURE_ATLAS_BIRD_MODEL"], let photos = environment["NATURE_ATLAS_BIRD_PHOTOS"] else { throw XCTSkip("No local bird model configured.") }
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
