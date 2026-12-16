import XCTest

/// The outing banner's height follows the page's width only, so every outing is as tall in one window.
final class OutingBannerTests: XCTestCase {
    func testHeightGrowsWithTheWidthBetweenItsLimits() {
        XCTAssertEqual(OutingBannerFrame.height(for: 600), 250)
        XCTAssertEqual(OutingBannerFrame.height(for: 803), 250)
        XCTAssertEqual(OutingBannerFrame.height(for: 1000), 311)
        XCTAssertEqual(OutingBannerFrame.height(for: 1315), 360)
        XCTAssertEqual(OutingBannerFrame.height(for: 2400), 360)
    }
}
