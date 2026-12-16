import CoreGraphics
import Foundation
import XCTest
@testable import NatureAtlasCore

final class AutoRatingTests: XCTestCase {
    /// A quality whose score lands exactly where asked: only the bird's size varies.
    private func quality(score: Double) -> BirdPhotoQuality {
        BirdPhotoQuality(birdSide: exp((score - 2.73) / 1.56), detail: 1, grain: 0)
    }

    func testGradesFollowTheFixedScale() {
        XCTAssertEqual(AutoRating.grade(quality(score: -3)), 1)
        XCTAssertEqual(AutoRating.grade(quality(score: -1)), 2)
        XCTAssertEqual(AutoRating.grade(quality(score: 0)), 3)
        XCTAssertEqual(AutoRating.grade(quality(score: 1)), 4)
        // A bigger bird with the same crispness scores higher; a grainier one lower.
        XCTAssertGreaterThan(BirdPhotoQuality(birdSide: 0.3, detail: 100, grain: 0.02).score, BirdPhotoQuality(birdSide: 0.1, detail: 100, grain: 0.02).score)
        XCTAssertLessThan(BirdPhotoQuality(birdSide: 0.3, detail: 100, grain: 0.08).score, BirdPhotoQuality(birdSide: 0.3, detail: 100, grain: 0.02).score)
    }

    func testOnlyTheBestFourInABurstBecomesFive() {
        let qualities = ["a": quality(score: 0.5), "b": quality(score: 1.5), "c": quality(score: 0), "d": quality(score: -2), "e": quality(score: 0.1), "f": quality(score: 3)]
        let stars = AutoRating.stars(qualities, bursts: [["a", "b", "c"], ["d", "e"], ["f"]])
        XCTAssertEqual(stars, ["a": 4, "b": 5, "c": 3, "d": 1, "e": 3, "f": 5])
        // A burst that never reaches 4 has no 5, and a photo with no measurement gets no stars.
        XCTAssertEqual(AutoRating.stars(["x": quality(score: 0)], bursts: [["x", "y"]]), ["x": 3])
    }

    func testReasonNamesWhatHeldThePhotoBack() {
        XCTAssertEqual(AutoRating.reason(BirdPhotoQuality(birdSide: 0.02, detail: 1, grain: 0), stars: 1), .small)
        XCTAssertEqual(AutoRating.reason(BirdPhotoQuality(birdSide: 0.2, detail: 1, grain: 0.1), stars: 2), .soft)
        XCTAssertEqual(AutoRating.reason(BirdPhotoQuality(birdSide: 0.2, detail: 1, grain: 0), stars: 5), .best)
    }

    func testCrispBirdMeasuresMoreDetailThanTheSameBirdBlurred() throws {
        let sharp = try XCTUnwrap(Self.bird(blur: 0)), soft = try XCTUnwrap(Self.bird(blur: 6))
        let area = CGRect(x: 100, y: 100, width: 400, height: 400)
        let a = try XCTUnwrap(BirdPhotoQuality.measure(sharp, area: area)), b = try XCTUnwrap(BirdPhotoQuality.measure(soft, area: area))
        XCTAssertGreaterThan(a.detail, b.detail * 2)
        XCTAssertGreaterThan(a.birdSide, 0.05); XCTAssertLessThan(a.birdSide, 0.6)
        XCTAssertGreaterThan(a.score, b.score)
    }

    func testCacheKeepsMeasurementsUntilTheFileOrAreaChanges() async throws {
        let folder = TestFolder.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = OriginalPhoto(path: "A/one.NEF", fileSize: 10, modified: 1, capturedAt: "2026-11-19T13:00:00")
        let none = OriginalPhoto(path: "A/two.NEF", fileSize: 10, modified: 1, capturedAt: "2026-11-19T13:00:01")
        let area = CGRect(x: 1, y: 2, width: 300, height: 300), value = BirdPhotoQuality(birdSide: 0.2, detail: 50, grain: 0.03)
        let cache = OriginalsCache(root: folder.appendingPathComponent("root"), directory: folder)
        await cache.record(value, area: area, for: photo)
        await cache.record(nil, area: area, for: none)
        try await cache.save()
        let reopened = OriginalsCache(root: folder.appendingPathComponent("root"), directory: folder)
        let found = await reopened.qualities([photo, none], areas: [photo.id: area, none.id: area])
        XCTAssertEqual(found[photo.id], .some(value))
        XCTAssertEqual(found.keys.contains(none.id), true); XCTAssertEqual(found[none.id], .some(nil))
        // The bird is now judged elsewhere, or the file changed: measure again.
        let moved = await reopened.qualities([photo], areas: [photo.id: area.offsetBy(dx: 10, dy: 0)])
        XCTAssertTrue(moved.isEmpty)
        let edited = OriginalPhoto(path: "A/one.NEF", fileSize: 11, modified: 2, capturedAt: "2026-11-19T13:00:00")
        let changed = await reopened.qualities([edited], areas: [edited.id: area])
        XCTAssertTrue(changed.isEmpty)
    }

    func testCacheWrittenBeforeMeasurementsStillOpensWithItsReadings() async throws {
        let folder = TestFolder.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = folder.appendingPathComponent("root").standardizedFileURL
        let photo = OriginalPhoto(path: "A/one.NEF", fileSize: 10, modified: 1, capturedAt: "2026-11-19T13:00:00")
        // The single file an earlier version wrote, before measurements were kept (no "qualities" key).
        let reading = try JSONEncoder().encode(BirdPhotoReading(imageSize: CGSize(width: 10, height: 10), areas: []))
        let legacy: [String: Any] = ["photos": [photo.id: try JSONSerialization.jsonObject(with: JSONEncoder().encode(photo))],
                                     "readings": [photo.id: ["fileSize": 10, "modified": 1, "model": "m", "reading": try JSONSerialization.jsonObject(with: reading)]]]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(String(ImportCanonical.hash(root.path).prefix(24)) + ".json")
        try JSONSerialization.data(withJSONObject: legacy).write(to: file)
        let reopened = OriginalsCache(root: root, directory: folder)
        let readings = await reopened.readings([photo], model: "m")
        XCTAssertEqual(readings.count, 1)
        try await reopened.save()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "split into parts on saving; the old single file goes")
        let again = OriginalsCache(root: root, directory: folder)
        let kept = await again.readings([photo], model: "m")
        XCTAssertEqual(kept.count, 1)
    }

    /// A dark, finely textured oval on a light ground, optionally smeared.
    private static func bird(blur: Int) -> CGImage? {
        let width = 600, height = 600
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(red: 0.85, green: 0.88, blue: 0.9, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let body = CGRect(x: 200, y: 230, width: 200, height: 140)
        context.addEllipse(in: body); context.clip()
        for row in stride(from: Int(body.minY), to: Int(body.maxY), by: 4) {
            for column in stride(from: Int(body.minX), to: Int(body.maxX), by: 4) {
                let shade: CGFloat = (row / 4 + column / 4) % 2 == 0 ? 0.15 : 0.45
                context.setFillColor(red: shade, green: shade * 0.9, blue: shade * 0.8, alpha: 1)
                context.fill(CGRect(x: column, y: row, width: 4, height: 4))
            }
        }
        context.resetClip()
        guard let image = context.makeImage(), blur > 0 else { return context.makeImage() }
        // Box blur by drawing shifted copies at low opacity.
        guard let smeared = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        smeared.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let steps = blur * 2 + 1
        for dx in -blur...blur { for dy in -blur...blur {
            smeared.setAlpha(1 / CGFloat(steps)); smeared.draw(image, in: CGRect(x: dx, y: dy, width: width, height: height))
        } }
        return smeared.makeImage()
    }
}
