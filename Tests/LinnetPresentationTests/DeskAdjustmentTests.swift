import CoreGraphics
import XCTest

/// The desk's automatic brightening, with exposure, highlights and shadows as its only controls.
final class DeskAdjustmentTests: XCTestCase {
    /// A grey picture with a bird-sized patch in the middle; `sky` adds a bright strip along the top.
    private func picture(ground: CGFloat, bird: CGFloat, sky: CGFloat? = nil) throws -> (CGImage, CGRect) {
        let size = CGSize(width: 600, height: 400), patch = CGRect(x: 200, y: 120, width: 200, height: 160)
        let context = try XCTUnwrap(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        func fill(_ value: CGFloat, _ rect: CGRect) { context.setFillColor(CGColor(srgbRed: value, green: value, blue: value, alpha: 1)); context.fill(rect) }
        fill(ground, CGRect(origin: .zero, size: size)); fill(bird, patch)
        if let sky { fill(sky, CGRect(x: 0, y: 340, width: 600, height: 60)) }
        return (try XCTUnwrap(context.makeImage()), patch)
    }
    func testADarkBirdIsBroughtUpAndADullPhotoIsBrightenedToItsWhites() throws {
        let (dark, area) = try picture(ground: 0.3, bird: 0.06)
        let up = DeskAdjustment.automatic(dark, area: area)
        XCTAssertGreaterThan(up.exposure, 1); XCTAssertGreaterThan(up.shadows, 0)
        // Enough exposure alone leaves the shadows where they are.
        let (dim, place) = try picture(ground: 0.3, bird: 0.14)
        XCTAssertGreaterThan(DeskAdjustment.automatic(dim, area: place).exposure, 1); XCTAssertEqual(DeskAdjustment.automatic(dim, area: place).shadows, 0)
        // Nothing is dark, nothing near white: a little exposure, no more than half a stop.
        let (dull, middle) = try picture(ground: 0.6, bird: 0.5)
        let little = DeskAdjustment.automatic(dull, area: middle)
        XCTAssertEqual(little.exposure, 0.5); XCTAssertEqual(little.highlights, 0)
        let (bright, spot) = try picture(ground: 0.8, bird: 0.6, sky: 1)
        XCTAssertTrue(DeskAdjustment.automatic(bright, area: spot).isNeutral, "A photo that already reaches white is left alone")
    }
    func testHighlightsAreHeldBackWhenABrightSkyWouldBurnOut() throws {
        let (backlit, area) = try picture(ground: 0.3, bird: 0.12, sky: 0.95)
        let value = DeskAdjustment.automatic(backlit, area: area)
        XCTAssertGreaterThan(value.exposure, 0); XCTAssertEqual(value.highlights, -60)
    }
}
