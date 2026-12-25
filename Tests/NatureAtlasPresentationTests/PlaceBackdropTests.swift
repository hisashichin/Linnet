import XCTest

/// The drawn map that stands where an outing has no photo.
@MainActor final class PlaceBackdropTests: XCTestCase {
    /// A country is drawn once: by its provinces where these make up its land, by its own outline where some are missing.
    func testACountryIsDrawnFromOneSetOfOutlines() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NatureAtlasApp/Resources")
        let regions = try JSONDecoder().decode([WorldRegion].self, from: Data(contentsOf: resources.appendingPathComponent("world-regions.json")))
        let provinces = try JSONDecoder().decode([ProvinceShape].self, from: Data(contentsOf: resources.appendingPathComponent("world-provinces.json")))
        let shapes = PlaceMapShapes(regions: { regions }, provinces: { code in provinces.filter { $0.country == code } })
        for code in ["JP", "CN", "TH", "US", "TW", "NO"] { XCTAssertTrue(shapes.provincesCover(code), code) }
        XCTAssertFalse(shapes.provincesCover("BB"), "most of the parishes of Barbados are too small to be in the set")
        XCTAssertFalse(shapes.provincesCover("??"))
        for code in ["JP", "TH"] { XCTAssertTrue(shapes.provinces(in: code).allSatisfy { $0.code.hasPrefix(code + "-") }) }
    }
}
