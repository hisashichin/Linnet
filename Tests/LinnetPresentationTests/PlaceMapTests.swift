import MapKit
import XCTest

/// Apple's map in the banner of an outing without a photo.
@MainActor final class PlaceMapTests: XCTestCase {
    /// Whatever the window's width, the map fills the banner and the place stays at its spot, where the dot is drawn.
    func testTheMapFillsEveryBannerWithThePlaceAtItsSpot() {
        for width in stride(from: 420.0, through: 2600, by: 61) {
            let banner = CGSize(width: width, height: OutingBannerFrame.height(for: width)), frame = PlaceMapFrame.frame(in: banner)
            XCTAssertLessThanOrEqual(frame.minX, 0.001); XCTAssertLessThanOrEqual(frame.minY, 0.001)
            XCTAssertGreaterThanOrEqual(frame.maxX, banner.width - 0.001); XCTAssertGreaterThanOrEqual(frame.maxY, banner.height - 0.001)
            XCTAssertEqual(frame.minX + frame.width * PlaceMapFrame.place.x, banner.width * PlaceMapFrame.place.x, accuracy: 0.01)
            XCTAssertEqual(frame.minY + frame.height * PlaceMapFrame.place.y, banner.height * PlaceMapFrame.place.y, accuracy: 0.01)
        }
        XCTAssertEqual(PlaceMapFrame.frame(in: CGSize(width: 900, height: 280)).size, PlaceMapFrame.size, "its words keep their size")
    }

    /// The ground asked for has the place at that spot and the same size in metres at every latitude.
    func testTheGroundAskedForIsTheSameSizeEverywhere() {
        for latitude in [-54.8, 0, 35.6, 69.6] {
            let ground = PlaceMapFrame.ground(latitude: latitude, longitude: 20), point = MKMapPoint(CLLocationCoordinate2D(latitude: latitude, longitude: 20))
            XCTAssertEqual((point.x - ground.minX) / ground.width, 0.7, accuracy: 1e-6)
            XCTAssertEqual((point.y - ground.minY) / ground.height, 0.45, accuracy: 1e-6)
            XCTAssertEqual(ground.height / MKMapPointsPerMeterAtLatitude(latitude), 360 * 22, accuracy: 1)
        }
    }

    func testAMapOfNothingButWaterIsKnown() {
        let light = CGColor(srgbRed: 0.47, green: 0.79, blue: 0.95, alpha: 1), dark = CGColor(srgbRed: 0.10, green: 0.14, blue: 0.36, alpha: 1)
        let paper = CGColor(srgbRed: 0.98, green: 0.98, blue: 0.97, alpha: 1), night = CGColor(srgbRed: 0.14, green: 0.18, blue: 0.23, alpha: 1)
        for (water, land) in [(light, paper), (dark, night)] {
            XCTAssertTrue(PlaceMaps.isSea(picture(water, land, land: 0)))
            XCTAssertFalse(PlaceMaps.isSea(picture(water, land, land: 0.03)), "an island is worth showing")
            XCTAssertFalse(PlaceMaps.isSea(picture(water, land, land: 1)))
        }
    }

    /// Only the latest maps are kept, and one that was fetched is there the next time the app opens.
    func testOnlyTheLatestMapsAreKept() throws {
        let folder = TestFolder.url.appendingPathComponent("PlaceMaps-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<8 {
            let file = folder.appendingPathComponent("\(index).jpg")
            try Data([1]).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(index))], ofItemAtPath: file.path)
        }
        PlaceMaps.prune(folder, keeping: 3)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["5.jpg", "6.jpg", "7.jpg"])
    }

    private func picture(_ water: CGColor, _ ground: CGColor, land: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: 1600, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(water); context.fill(CGRect(x: 0, y: 0, width: 1600, height: 360))
        context.setFillColor(ground); context.fill(CGRect(x: 900, y: 0, width: 1600 * land, height: 360))
        return context.makeImage()!
    }
}
