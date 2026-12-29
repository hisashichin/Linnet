import Metal
import XCTest

@MainActor final class OpeningTests: XCTestCase {
    private let page = CGSize(width: 844, height: 548)
    private let rest = CGPoint(x: 422, y: 118)

    /// Everything only ever goes forward: a planet that shrank and grew again, or a light that went back, would be seen.
    func testTheOpeningOnlyGoesForward() {
        for timeline in [OpeningTimeline.first, .daily] {
            var before = timeline.state(at: 0, in: page, rest: rest)
            for step in 1...600 {
                let now = timeline.state(at: Double(step) / 120, in: page, rest: rest)
                XCTAssertLessThanOrEqual(now.scale, before.scale + 1e-9)
                for (old, new) in [(before.rise, now.rise), (before.one, now.one), (before.two, now.two), (before.morph, now.morph), (before.tone, now.tone), (before.plate, now.plate), (before.turn, now.turn)] {
                    XCTAssertGreaterThanOrEqual(new, old - 1e-9)
                }
                before = now
            }
        }
    }
    /// The planet's upper edge comes from below the page, and the icon comes to rest exactly where the page's own stands.
    func testItBeginsBelowThePageAndEndsOnTheWelcomePagesIcon() {
        let start = OpeningTimeline.first.state(at: 0, in: page, rest: rest)
        XCTAssertGreaterThan(start.center.y - OpeningTimeline.planet * start.scale, page.height)
        let end = OpeningTimeline.first.state(at: 4.4, in: page, rest: rest)
        XCTAssertEqual(end.center.x, rest.x, accuracy: 0.01); XCTAssertEqual(end.center.y, rest.y, accuracy: 0.01)
        XCTAssertEqual(end.scale * 168, Double(OpeningTimeline.rest), accuracy: 0.01)
        XCTAssertEqual([end.morph, end.tone, end.plate, end.turn, end.rise], [1, 1, 1, 1, 1])
        // Every other launch: in the middle of the window, whatever its size, and finished before the page may show.
        let daily = OpeningTimeline.daily.state(at: OpeningTimeline.daily.content, in: CGSize(width: 1600, height: 900))
        XCTAssertEqual(daily.center, CGPoint(x: 800, y: 450)); XCTAssertEqual([daily.morph, daily.tone, daily.plate], [1, 1, 1])
    }
    func testTheBirdsDistancesMatchItsOutline() {
        let cells = OpeningBird.distances(), side = OpeningBird.side
        func at(_ x: Float, _ y: Float) -> Float { cells[Int((y + 100) / 200 * Float(side)) * side + Int((x + 100) / 200 * Float(side))] }
        XCTAssertLessThan(at(20, -20), -2, "within the bird"); XCTAssertGreaterThan(at(-60, -60), 30); XCTAssertGreaterThan(at(0, 80), 20)
        for point in OpeningBird.outline where abs(point.x) < 95 && abs(point.y) < 95 { XCTAssertEqual(at(point.x, point.y), 0, accuracy: 0.6) }
    }
    /// Before the night turns into the bird nothing dark lies outside the planet: once it did, as corners of black.
    func testNothingDarkLiesOutsideThePlanetBeforeTheBird() async throws {
        let prepared = await OpeningPainter.prepare()
        let painter = try XCTUnwrap(prepared)
        for light in [true, false] {
            for (timeline, until) in [(OpeningTimeline.first, 1.6), (.daily, 0.22)] {
                for time in stride(from: 0.02, to: until, by: 0.04) {
                    let state = timeline.state(at: time, in: page, rest: rest), pixels = try draw(painter, state, light: light)
                    var stray = 0
                    for y in stride(from: 0, to: 548, by: 2) {
                        for x in stride(from: 0, to: 844, by: 2) {
                            let far = hypot(Double(x) + 0.5 - state.center.x, Double(y) + 0.5 - state.center.y) - OpeningTimeline.planet * state.scale
                            guard far > 1.5 else { continue }
                            let at = (y * 844 + x) * 4, alpha = Double(pixels[at + 3]) / 255, blue = Double(pixels[at]) / 255
                            // The air is a bright blue; anything there that is dark for how solid it is, is the night.
                            if alpha > 0.1, blue / alpha < 0.8 { stray += 1 }
                        }
                    }
                    XCTAssertEqual(stray, 0, "\(timeline.kind) \(time) light \(light)")
                }
            }
        }
    }
    private func draw(_ painter: OpeningPainter, _ state: OpeningTimeline.State, light: Bool) throws -> [UInt8] {
        let width = Int(page.width), height = Int(page.height)
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        shape.usage = [.renderTarget, .shaderRead]; shape.storageMode = .shared
        let texture = try XCTUnwrap(painter.device.makeTexture(descriptor: shape))
        try XCTUnwrap(painter.draw(state, light: light, scale: 1, into: texture)).waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return pixels
    }

    // MARK: When it plays

    func testOtherModelsHaveNoOpening() {
        let model = AppModel()
        XCTAssertEqual(model.opening.phase, .over); XCTAssertTrue(model.opening.showsPage); XCTAssertFalse(model.opening.covers)
        model.opening.decide(.first); XCTAssertEqual(model.opening.phase, .over, "once, at launch")
    }
    /// The page shows once both are there: the short run has ended and the home page is ready.
    func testTheDailyOpeningWaitsForThePage() async throws {
        let opening = OpeningModel(plays: true)
        XCTAssertTrue(opening.covers)
        opening.decide(.daily)
        try await wait { opening.began != nil }
        opening.skip(); XCTAssertTrue(opening.covers, "skipped, but the page is not ready")
        opening.pageIsReady(); XCTAssertFalse(opening.covers)
        try await wait { opening.phase == .over }
        opening.decide(.daily); XCTAssertEqual(opening.phase, .over)
    }
    func testAPageReadyEarlyWaitsForTheRunToEnd() async throws {
        let opening = OpeningModel(plays: true)
        opening.decide(.daily); opening.pageIsReady()
        try await wait { opening.began != nil }
        XCTAssertTrue(opening.covers)
        try await wait { opening.phase == .over }
        XCTAssertTrue(opening.showsPage)
    }
    func testSkippingTheFirstOpeningBringsThePageIn() async throws {
        let opening = OpeningModel(plays: true)
        opening.decide(.first); XCTAssertFalse(opening.covers); XCTAssertFalse(opening.showsPage)
        try await wait { opening.began != nil }
        opening.skip(); XCTAssertTrue(opening.showsPage); XCTAssertFalse(opening.iconRests)
        try await wait { opening.phase == .over }
        XCTAssertTrue(opening.iconRests)
    }
    /// With less motion nothing is drawn: the page comes in after a moment, not after the whole run.
    func testLessMotionIsAShortFade() async throws {
        let opening = OpeningModel(plays: true, reducesMotion: true)
        opening.decide(.first)
        try await wait { opening.began != nil }
        let began = Date()
        try await wait { opening.showsPage }
        XCTAssertLessThan(Date().timeIntervalSince(began), 1.5)
    }
    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition())
    }
}
