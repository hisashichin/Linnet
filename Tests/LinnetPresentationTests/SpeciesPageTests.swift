import XCTest

/// The species' page with a photo: the photo and the sightings at the left, one unbroken column at the right.
final class SpeciesPageTests: XCTestCase {
    func testThePhotoAndTheColumnFillThePageAtEveryWidth() {
        for (width, side, height) in [(876.0, 340.0, 343.0), (1086, 380, 456), (1476, 380, 500)] as [(CGFloat, CGFloat, CGFloat)] {
            let page = SpeciesPageLayout(width: width)
            XCTAssertEqual(page.side, side, "\(width)"); XCTAssertEqual(page.photoHeight, height, "\(width)")
            XCTAssertEqual(page.photoWidth + SpeciesPageLayout.gap + page.side, width)
        }
    }
    /// Beside a tall introduction (a narrow window, a long name) the photo grows with it, so what lies under both still starts level.
    func testThePhotoIsAsTallAsWhatStandsBesideIt() {
        let page = SpeciesPageLayout(width: 876)
        XCTAssertEqual(page.photoHeight(beside: 0), page.photoHeight, "before it is measured")
        XCTAssertEqual(page.photoHeight(beside: page.photoHeight + SpeciesPageLayout.between / 2), page.photoHeight)
        XCTAssertEqual(page.photoHeight(beside: 410), 393)
    }
    /// The column's rows (the numbers, the first sighting, the months over two) take the sightings' lines and end where they end.
    func testTheColumnsRowsAreTheSightings() {
        XCTAssertEqual(SpeciesPageLayout.rows, 4)
        XCTAssertEqual(SpeciesPageLayout.listHeight, SpeciesPageLayout.row * (1 + 1 + 2) + SpeciesPageLayout.listInset * 2)
    }
    /// A finished photo is shown as it was made, however small the bird in it; only another shape cuts it, and then the head stays.
    func testALargePhotoIsShownWhole() {
        let size = CGSize(width: 6000, height: 4000), small = CGRect(x: 0.7, y: 0.4, width: 0.05, height: 0.06)
        XCTAssertEqual(PhotoSubjectCache.crop(small, size: size, aspect: 1.5, focus: .whole), CGRect(origin: .zero, size: size))
        XCTAssertLessThan(PhotoSubjectCache.crop(small, size: size, aspect: 1.5, focus: .card).width, 3000, "a card goes to the bird")
        let standing = CGRect(x: 0.4, y: 0.1, width: 0.2, height: 0.85), cut = PhotoSubjectCache.crop(standing, size: size, aspect: 2.15, focus: .whole)
        XCTAssertEqual(cut.width, 6000); XCTAssertLessThan(cut.minY, 400, "above the head"); XCTAssertGreaterThan(cut.maxY, 2500)
        let upright = PhotoSubjectCache.crop(CGRect(x: 0.2, y: 0.1, width: 0.5, height: 0.6), size: CGSize(width: 4000, height: 6000), aspect: 1.5, focus: .whole)
        XCTAssertEqual(upright.width, 4000); XCTAssertLessThan(upright.minY, 600)
    }
}
