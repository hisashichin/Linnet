@testable import LinnetCore
import SwiftUI
import XCTest

/// How the works wall moves: after the arrow keys, and to the side under the inspector.
@MainActor final class WallMotionTests: XCTestCase {
    /// The columns of the page of works to identify all fit the smallest window, and the inspector is never wider than the page can spare.
    func testTheInspectorLeavesThePageItsRoom() {
        func width(_ chosen: CGFloat, _ room: CGFloat) -> CGFloat { AtlasInspectorSplit<EmptyView, EmptyView>.width(chosen, in: room, page: OrganizeMetrics.page) }
        // 980 wide, less the rail and the margin.
        XCTAssertEqual(width(400, 919), 319); XCTAssertEqual(width(320, 919), 319); XCTAssertEqual(width(300, 919), 300)
        XCTAssertEqual(width(400, 1219), 400); XCTAssertEqual(width(320, 1219), 320)
        XCTAssertEqual(width(320, 700), AtlasShellStyle.inspectorMinimumWidth); XCTAssertEqual(width(320, 0), 320, "before the room is known")
        XCTAssertGreaterThanOrEqual(919 - AtlasShellStyle.inspectorMinimumWidth, OrganizeMetrics.page)
    }
    func testItComesToRestWithoutSwingingAndKeepsItsSpeedWhenSentOn() {
        var wall = Settling(place: 0), before: CGFloat = 0, fastest: CGFloat = 0, frames = 0
        while wall.move(to: 300, over: 1 / 60.0) { XCTAssertGreaterThanOrEqual(wall.place, before); XCTAssertLessThanOrEqual(wall.place, 300.3); fastest = max(fastest, wall.place - before); before = wall.place; frames += 1 }
        XCTAssertEqual(wall.place, 300); XCTAssertLessThan(frames, 40); XCTAssertLessThan(fastest, 60, "no jump")
        // The next key comes while it is still going: it does not stop and set off again.
        wall = Settling(place: 0); for _ in 0..<5 { _ = wall.move(to: 150, over: 1 / 60.0) }
        let speed = wall.speed, place = wall.place; _ = wall.move(to: 300, over: 1 / 60.0)
        XCTAssertGreaterThan(speed, 0); XCTAssertGreaterThan(wall.speed, speed * 0.9); XCTAssertGreaterThan(wall.place, place)
        // A screen that shows fewer frames gets to the same place in the same time.
        var fast = Settling(place: 0), slow = Settling(place: 0); for _ in 0..<12 { _ = fast.move(to: 100, over: 1 / 120.0) }; for _ in 0..<3 { _ = slow.move(to: 100, over: 1 / 30.0) }
        XCTAssertEqual(fast.place, slow.place, accuracy: 0.01)
    }
    private func swipe(_ steps: [CGPoint], from x: CGFloat = 0, most: CGFloat = 300, pause: TimeInterval = 0.016) -> (SidewaysSwipe.Outcome, SidewaysSwipe.Outcome) {
        var swipe = SidewaysSwipe(), time = 10.0, moved = SidewaysSwipe.Outcome.notMine; swipe.begin(at: x, time: time)
        for step in steps { time += 0.016; moved = swipe.move(step, time: time, most: most) }
        return (moved, swipe.end(time: time + pause, most: most))
    }
    func testASwipeGoesWithTheFingersAndRestsAtAnEnd() {
        // To the left the photos under the inspector come out; let go on the way it goes on to the end.
        let left = swipe(Array(repeating: CGPoint(x: -10, y: 1), count: 8))
        XCTAssertEqual(left.0, .follow(80)); guard case .settle(let to, let speed) = left.1 else { return XCTFail() }; XCTAssertEqual(to, 300); XCTAssertGreaterThan(speed, 160)
        guard case .settle(let back, _) = swipe(Array(repeating: CGPoint(x: 10, y: 0), count: 6), from: 300).1 else { return XCTFail() }; XCTAssertEqual(back, 0)
        // Held still before letting go, the nearer end.
        guard case .settle(let near, let still) = swipe(Array(repeating: CGPoint(x: -10, y: 0), count: 8), pause: 0.3).1 else { return XCTFail() }; XCTAssertEqual(near, 0); XCTAssertEqual(still, 0)
        guard case .settle(let far, _) = swipe(Array(repeating: CGPoint(x: -10, y: 0), count: 20), pause: 0.3).1 else { return XCTFail() }; XCTAssertEqual(far, 300)
    }
    func testUpAndDownStaysTheWalls() {
        // It may begin a little askew.
        let down = swipe([CGPoint(x: 1, y: 0)] + Array(repeating: CGPoint(x: 1, y: -12), count: 8))
        XCTAssertEqual(down.0, .notMine); XCTAssertEqual(down.1, .notMine)
    }
    func testItResistsPastAnEnd() {
        XCTAssertEqual(SidewaysSwipe.held(120, most: 300), 120); XCTAssertEqual(SidewaysSwipe.held(300, most: 300), 300)
        let little = SidewaysSwipe.held(340, most: 300) - 300, much = SidewaysSwipe.held(700, most: 300) - 300
        XCTAssertGreaterThan(little, 10); XCTAssertLessThan(little, 40); XCTAssertGreaterThan(much, little); XCTAssertLessThan(much, 120)
        XCTAssertEqual(SidewaysSwipe.held(-40, most: 300), -little, accuracy: 0.001)
    }

    /// 整理's grid is laid out once for the width it is going to: at the start its photos look as they did, at the end they are what they are.
    func testAGridOnItsWayLooksAsItDidAtBothEnds() throws {
        for (start, end, margin, next) in [(CGFloat(760), CGFloat(440), CGFloat(27), CGFloat(23)), (440, 760, 23, 27)] {
            let from = PhotoWallGeometry(itemCount: 200, width: start, columns: 7, horizontalInset: margin), to = PhotoWallGeometry(itemCount: 200, width: end, columns: 7, horizontalInset: next)
            let before = from.frames[0], after = to.frames[0]
            func slide(_ anchor: (index: Int, past: CGFloat)?) -> PhotoGridSlide {
                PhotoGridSlide(from: .init(width: start, side: before.width, inset: before.minX), to: .init(width: end, side: after.width, inset: after.minX), margin: after.minY, anchor: anchor)
            }
            let top = slide(nil)
            for (width, grid) in [(start, from), (end, to)] {
                let scale = top.scale(at: width), at = top.origin(at: width) { to.frames[$0].minY }
                // At the very top it stays there, the margins do not grow or shrink with the photos, and every photo is in its place.
                for index in [0, 6, 7, 41] {
                    XCTAssertEqual((to.frames[index].minX - at.x) * scale, grid.frames[index].minX, accuracy: 0.01); XCTAssertEqual((to.frames[index].minY - at.y) * scale, grid.frames[index].minY, accuracy: 0.01)
                }
                XCTAssertEqual(after.width * scale, grid.frames[0].width, accuracy: 5)
            }
            // Further down the row at the top is the same one, as far past.
            XCTAssertEqual(slide((index: 70, past: 0.25)).origin(at: start) { to.frames[$0].minY }.y, to.frames[70].minY + after.height * 0.25, accuracy: 0.01)
        }
    }
}
