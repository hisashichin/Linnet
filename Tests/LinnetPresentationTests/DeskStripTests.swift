import XCTest

final class DeskStripTests: XCTestCase {
    /// A burst stands in the middle of the photo while the name at the right leaves room for it; a longer one starts at the edge.
    func testABurstStandsInTheMiddleWhileThereIsRoom() {
        XCTAssertEqual(DeskStrip.leading(1, in: 800), 364)
        XCTAssertEqual(DeskStrip.leading(3, in: 800), 286)
        XCTAssertEqual(DeskStrip.leading(5, in: 800), 208)
        XCTAssertEqual(DeskStrip.leading(6, in: 800), 169)
        XCTAssertEqual(DeskStrip.leading(7, in: 800), 12, "it would reach the name")
        XCTAssertEqual(DeskStrip.leading(40, in: 800), 12)
    }
    /// Only photos that go on under the name fade out before it: the last of ten that all fit looked half gone.
    func testOnlyABurstThatGoesOnFadesOut() {
        for count in 1...8 { XCTAssertFalse(DeskStrip.goesOn(count, in: 800), "\(count)") }
        for count in 9...40 { XCTAssertTrue(DeskStrip.goesOn(count, in: 800), "\(count)") }
    }
}
