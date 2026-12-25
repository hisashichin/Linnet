import XCTest

final class DeskStripTests: XCTestCase {
    /// A burst stands in the middle of the photo while the name at the right leaves room for it; a longer one starts at the edge.
    func testABurstStandsInTheMiddleWhileThereIsRoom() {
        XCTAssertEqual(DeskStrip.leading(1, in: 800), 364)
        XCTAssertEqual(DeskStrip.leading(3, in: 800), 286)
        XCTAssertEqual(DeskStrip.leading(5, in: 800), 208)
        XCTAssertEqual(DeskStrip.leading(6, in: 800), 12, "it would reach the name")
        XCTAssertEqual(DeskStrip.leading(40, in: 800), 12)
    }
}
