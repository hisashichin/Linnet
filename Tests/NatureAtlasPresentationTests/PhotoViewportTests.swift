import SwiftUI
import XCTest

final class PhotoViewportTests: XCTestCase {
    private func viewport() -> PhotoViewport { var value = PhotoViewport(); value.resize(CGSize(width: 900, height: 600)); value.adopt(CGSize(width: 6048, height: 4032)); return value }

    func testStartsWithTheWholePhotoAndNeverZoomsOutPastIt() {
        var value = viewport()
        XCTAssertTrue(value.isFitted); XCTAssertEqual(value.frame.width, 900, accuracy: 1)
        value.zoom(by: 0.1, at: .zero)
        XCTAssertTrue(value.isFitted); XCTAssertEqual(value.visible.width, 6048, accuracy: 1)
        value.zoom(by: 10_000, at: .zero); XCTAssertEqual(value.scale, value.maximumScale)
    }

    func testZoomKeepsThePixelUnderThePointer() {
        var value = viewport(); let point = CGPoint(x: 620, y: 220)
        func pixel(_ v: PhotoViewport) -> CGPoint { CGPoint(x: (point.x - v.frame.minX) / v.scale, y: (point.y - v.frame.minY) / v.scale) }
        let before = pixel(value)
        for factor in [1.4, 2.0, 0.8] as [CGFloat] { value.zoom(by: factor, at: point) }
        XCTAssertEqual(pixel(value).x, before.x, accuracy: 0.01); XCTAssertEqual(pixel(value).y, before.y, accuracy: 0.01)
    }

    func testMovingStopsAtTheEdges() {
        var value = viewport(); value.zoom(by: 4, at: CGPoint(x: 450, y: 300))
        value.pan(by: CGSize(width: 1_000_000, height: 1_000_000)); XCTAssertEqual(value.visible.origin.x, 0, accuracy: 0.01); XCTAssertEqual(value.visible.origin.y, 0, accuracy: 0.01)
        value.move(to: CGPoint(x: 1_000_000, y: 1_000_000)); XCTAssertEqual(value.visible.maxX, 6048, accuracy: 0.01); XCTAssertEqual(value.visible.maxY, 4032, accuracy: 0.01)
    }

    func testShowsTheBirdWholeAndCentredWhereThereIsRoom() {
        var value = viewport(); let bird = CGRect(x: 2700, y: 1650, width: 702, height: 702)
        value.show(bird)
        XCTAssertTrue(value.visible.contains(bird.insetBy(dx: 1, dy: 1))); XCTAssertEqual(value.visible.midX, bird.midX, accuracy: 1)
        value.show(CGRect(x: 0, y: 0, width: 320, height: 320)); XCTAssertEqual(value.visible.minX, 0, accuracy: 0.01)
    }

    func testResizingAndTheNextFrameKeepThePlace() {
        var value = viewport(); value.show(CGRect(x: 1000, y: 1000, width: 900, height: 600)); let place = value.center
        value.resize(CGSize(width: 1500, height: 900)); XCTAssertEqual(value.center.x, place.x, accuracy: 1); XCTAssertFalse(value.isFitted)
        value.adopt(CGSize(width: 6048, height: 4032)); XCTAssertEqual(value.center, place)
        value.adopt(CGSize(width: 3024, height: 2016)); XCTAssertEqual(value.center.x, place.x / 2, accuracy: 1)
        value.fit(); value.resize(CGSize(width: 500, height: 900)); XCTAssertTrue(value.isFitted)
    }

    @MainActor func testZoomByHandFollowsTheBirdUnlessLookingElsewhereAndEndsWithTheBurst() {
        let canvas = DeskCanvas(), size = CGSize(width: 6048, height: 4032), bird = CGRect(x: 2700, y: 1650, width: 702, height: 702)
        canvas.resize(CGSize(width: 900, height: 600)); canvas.show(imageSize: size, region: bird)
        XCTAssertEqual(canvas.mode, .bird); XCTAssertFalse(canvas.viewport.isFitted)
        canvas.pan(by: CGSize(width: 80, height: 40)); canvas.zoom(by: 1.2); XCTAssertEqual(canvas.mode, .manual); let zoom = canvas.viewport.scale
        canvas.show(imageSize: size, region: CGRect(x: 3400, y: 1650, width: 702, height: 702))
        XCTAssertEqual(canvas.viewport.scale, zoom); XCTAssertEqual(canvas.viewport.visible.midX, 3751, accuracy: 1)
        canvas.move(to: CGPoint(x: 1000, y: 1000)); let place = canvas.viewport
        canvas.show(imageSize: size, region: CGRect(x: 3400, y: 1650, width: 702, height: 702)); XCTAssertEqual(canvas.viewport, place)
        canvas.reset(); canvas.show(imageSize: size, region: bird); XCTAssertEqual(canvas.viewport.visible.midX, bird.midX, accuracy: 1)
        canvas.toggle(); XCTAssertTrue(canvas.viewport.isFitted)
        canvas.pan(by: CGSize(width: 80, height: 0)); XCTAssertEqual(canvas.mode, .full, "there is nowhere to move in a whole photo")
        canvas.toggle(); XCTAssertEqual(canvas.mode, .bird)
        canvas.show(imageSize: size, region: nil); XCTAssertTrue(canvas.viewport.isFitted)
        canvas.reset(); canvas.show(imageSize: size, region: CGRect(x: 3000, y: 2000, width: 96, height: 96))
        XCTAssertGreaterThanOrEqual(canvas.viewport.visible.height, 400, "a tight find is not shown at full magnification")
        canvas.show(imageSize: size, region: bird); let held = canvas.viewport
        canvas.hold(); canvas.found(CGRect(x: 2900, y: 1800, width: 96, height: 96)); XCTAssertEqual(canvas.viewport, held, "looking again does not move the view")
    }

    @MainActor func testAnOriginalCoverIsDecodedAroundItsBirdAndTheBirdFillsAboutHalfTheCard() {
        // A 280-pixel bird in a 6048 × 4032 preview, near the right edge.
        let size = CGSize(width: 6048, height: 4032), bird = CGRect(x: 5600, y: 1900, width: 280, height: 200)
        let cover = OriginalCover(originalID: UUID(), url: URL(fileURLWithPath: "/x.NEF"),
                                  subject: CGRect(x: bird.minX / size.width, y: bird.minY / size.height, width: bird.width / size.width, height: bird.height / size.height), size: size)
        let around = try! XCTUnwrap(cover.around)
        XCTAssertEqual(around.width, 1120, accuracy: 1, "four birds wide"); XCTAssertEqual(around.height, around.width)
        XCTAssertEqual(around.maxX, size.width, accuracy: 1, "kept inside the picture")
        XCTAssertTrue(around.contains(bird))
        let inside = try! XCTUnwrap(cover.subjectInside)
        let cut = PhotoSubjectCache.crop(inside, size: CGSize(width: 1024, height: 1024), aspect: 1, focus: .original)
        XCTAssertEqual(inside.width * 1024 / cut.width, 0.5, accuracy: 0.05, "the bird is half the card across")
        // A tiny bird still decodes at least 800 pixels, so the card is not an enlarged handful of pixels.
        let tiny = OriginalCover(originalID: UUID(), url: URL(fileURLWithPath: "/x.NEF"), subject: CGRect(x: 0.5, y: 0.5, width: 0.01, height: 0.01), size: size)
        XCTAssertEqual(tiny.around?.width ?? 0, 800, accuracy: 1)
        XCTAssertNil(OriginalCover(originalID: UUID(), url: URL(fileURLWithPath: "/x.NEF"), subject: nil, size: size).around)
    }

    /// An outing opened before its photos were read kept the banner cut in the middle, the bird's head off, until it was
    /// opened again: once the bird is known the same picture is cut anew, without being read again.
    @MainActor func testABannerIsCutAnewWhenTheBirdIsFoundAfterItIsShown() async throws {
        // 800 × 600: a red band where the bird's head is (the top tenth), the rest blue. The banner shows a 250-high strip.
        let context = try XCTUnwrap(CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 540, width: 800, height: 60))
        let picture = try XCTUnwrap(context.makeImage())
        @MainActor final class Reads { var pictures = 0, bird: CGRect? }
        let reads = Reads()
        func banner(_ photo: String, _ area: CGRect?) -> some View {
            OriginalBannerImage(photoID: photo, area: area) { _ in reads.pictures += 1; return picture } bird: { reads.bird }.frame(width: 800, height: 250)
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 250), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let host = NSHostingView(rootView: banner("a", nil)); window.contentView = host; window.orderFront(nil)
        func topIsRed() async throws -> Bool {
            for _ in 0..<20 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds)); host.cacheDisplay(in: host.bounds, to: bitmap)
            let color = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 10)?.usingColorSpace(.sRGB)); return color.redComponent > color.blueComponent
        }
        var red = try await topIsRed(); XCTAssertFalse(red, "the middle while the bird is not known"); XCTAssertEqual(reads.pictures, 1)
        reads.bird = CGRect(x: 0.3, y: 0, width: 0.4, height: 0.9); host.rootView = banner("a", CGRect(x: 240, y: 0, width: 320, height: 540))
        red = try await topIsRed(); XCTAssertTrue(red, "the head is kept once the bird is found"); XCTAssertEqual(reads.pictures, 1, "the picture is not read again")
        reads.bird = nil; host.rootView = banner("a", nil)
        red = try await topIsRed(); XCTAssertTrue(red, "not known for a moment: the cut stays")
        host.rootView = banner("b", nil)
        red = try await topIsRed(); XCTAssertFalse(red, "another photo starts over"); XCTAssertEqual(reads.pictures, 2)
    }

    func testAnOutingCardIsASquareAboutTwoBirdsWideCentredOnTheBird() {
        let bird = CGRect(x: 3000, y: 2000, width: 300, height: 200)
        let card = OutingsModel.cardSquare(bird)
        XCTAssertEqual(card.width, 600); XCTAssertEqual(card.height, 600)
        XCTAssertEqual(card.midX, bird.midX, accuracy: 1); XCTAssertEqual(card.midY, bird.midY, accuracy: 1)
        XCTAssertEqual(OutingsModel.cardSquare(CGRect(x: 100, y: 100, width: 40, height: 30)).width, 320, "a distant bird is not enlarged past 320 pixels")
    }

    func testTheProcessingCardCountsThePhotoBeingReadNotTheLastSave() {
        // 288 photos, none read before the run, the run at 121: the card says 121, not the 100 last saved.
        XCTAssertEqual(OutingProgress.identifiedCount(total: 288, unread: 188, run: (done: 121, of: 288)), 121)
        // 1000 read earlier, 347 in this run, 40 done.
        XCTAssertEqual(OutingProgress.identifiedCount(total: 1347, unread: 347, run: (done: 40, of: 347)), 1040)
        XCTAssertEqual(OutingProgress.identifiedCount(total: 1347, unread: 7, run: nil), 1340)
    }

    func testASpeciesMonthsJoinAllYearsAndItsFirstDate() {
        XCTAssertEqual(SpeciesMonths.seen(["2025-12", "2026-11", "2026-12"], first: "2025-12-10"), [11, 12])
        XCTAssertEqual(SpeciesMonths.seen(["2026-11"], first: "2023-04-02"), [4, 11], "a first sighting known from a photo alone counts")
        XCTAssertEqual(SpeciesMonths.seen([], first: "2017"), [], "a year alone says no month")
        XCTAssertEqual(SpeciesMonths.seen(["2026-13", ""], first: nil), [])
    }
}
