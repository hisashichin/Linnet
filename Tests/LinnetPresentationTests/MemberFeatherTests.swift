@testable import LinnetCore
import XCTest

@MainActor final class MemberFeatherTests: XCTestCase {
    func testAFeatherIsAlwaysTheSameAndDoesNotLookLikeThoseAlreadyThere() {
        var given: [Int] = []
        for i in 0..<6 {
            let id = UUID(uuidString: "00000000-0000-4000-8000-00000000000\(i)")!, pick = MemberFeather.pick(for: id, beside: given)
            XCTAssertEqual(pick, MemberFeather.pick(for: id, beside: given)); XCTAssertTrue(given.allSatisfy { MemberFeather.apart($0, pick) >= MemberFeather.distinct }, "\(i): \(pick) beside \(given)"); given.append(pick)
        }
        // More members than there are feathers: still one of them.
        for _ in 0..<30 { given.append(MemberFeather.pick(for: UUID(), beside: given)) }
        XCTAssertTrue(given.allSatisfy { (0..<MemberFeather.count).contains($0) })
    }
    func testTheOnesThatLookAlikeWhenSmallAreCloserThanThat() {
        func index(_ name: String) -> Int { MemberFeather.index(name)! }
        XCTAssertLessThan(MemberFeather.apart(index("mallard"), index("pitta")), MemberFeather.distinct); XCTAssertLessThan(MemberFeather.apart(index("mandarin"), index("redstart")), MemberFeather.distinct)
        XCTAssertGreaterThan(MemberFeather.apart(index("linnet"), index("kingfisher")), MemberFeather.distinct); XCTAssertEqual(MemberFeather.apart(3, 3), 0)
        XCTAssertEqual((0..<MemberFeather.count).compactMap { MemberFeather.index(MemberFeather.name($0)) }, Array(0..<MemberFeather.count)); XCTAssertNil(MemberFeather.index("dodo"))
    }
    func testInTheSetupEveryoneHasOneBeforeTheyHaveAName() {
        let setup = SetupModel(); XCTAssertTrue(setup.members[0].name.isEmpty)
        for _ in 0..<3 { setup.add() }
        let feathers = setup.members.map(\.feather)
        for (i, a) in feathers.enumerated() { for b in feathers.dropFirst(i + 1) { XCTAssertGreaterThanOrEqual(MemberFeather.apart(a, b), MemberFeather.distinct) } }
    }
}
