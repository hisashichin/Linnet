import AppKit
import SwiftUI
import XCTest

final class TooltipLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let size = CGSize(width: 160 + AtlasPopoverStyle.shadowInset * 2, height: 34 + AtlasPopoverStyle.shadowInset * 2)
    private func bubble(_ panel: CGRect) -> CGRect {
        panel.insetBy(dx: AtlasTooltipLayout.shadowInset, dy: AtlasTooltipLayout.shadowInset)
    }

    func testSidebarLabelSitsToTheRightOfItsAnchor() {
        let anchor = CGRect(x: 12, y: 400, width: 44, height: 44)
        let frame = AtlasTooltipLayout.frame(anchor: anchor, size: size, visibleFrame: screen, edge: .right)
        XCTAssertEqual(frame.minX + AtlasTooltipLayout.shadowInset - anchor.maxX, 8)
        XCTAssertEqual(frame.midY, anchor.midY)
    }

    func testSidebarFlipsLeftAtTheRightScreenEdge() {
        let anchor = CGRect(x: 1370, y: 400, width: 44, height: 44)
        let frame = AtlasTooltipLayout.frame(anchor: anchor, size: size, visibleFrame: screen, edge: .right)
        XCTAssertLessThan(frame.maxX - AtlasTooltipLayout.shadowInset, anchor.minX)
        XCTAssertTrue(screen.insetBy(dx: 8, dy: 8).contains(bubble(frame)))
    }

    func testToolbarLabelSitsBelowItsAnchor() {
        let anchor = CGRect(x: 800, y: 830, width: 38, height: 38)
        let frame = AtlasTooltipLayout.frame(anchor: anchor, size: size, visibleFrame: screen, edge: .below)
        XCTAssertEqual(anchor.minY - (frame.maxY - AtlasTooltipLayout.shadowInset), 8)
        XCTAssertEqual(frame.midX, anchor.midX)
    }

    func testToolbarFlipsAboveAtTheBottomEdge() {
        let anchor = CGRect(x: 800, y: 8, width: 38, height: 38)
        let frame = AtlasTooltipLayout.frame(anchor: anchor, size: size, visibleFrame: screen, edge: .below)
        XCTAssertGreaterThan(frame.minY + AtlasTooltipLayout.shadowInset, anchor.maxY)
        XCTAssertTrue(screen.insetBy(dx: 8, dy: 8).contains(bubble(frame)))
    }

    func testCornerLabelStaysOnTheScreenWithoutMovingTheAnchor() {
        let anchor = CGRect(x: 1400, y: 850, width: 38, height: 38)
        let frame = AtlasTooltipLayout.frame(anchor: anchor, size: size, visibleFrame: screen, edge: .below)
        XCTAssertEqual(bubble(frame).maxX, screen.maxX - 8)
        XCTAssertEqual(anchor, CGRect(x: 1400, y: 850, width: 38, height: 38))
    }

    func testSecondaryDisplayWithNegativeCoordinates() {
        let display = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        let frame = AtlasTooltipLayout.frame(anchor: CGRect(x: -1900, y: -180, width: 44, height: 44), size: size, visibleFrame: display, edge: .right)
        XCTAssertTrue(display.insetBy(dx: 8, dy: 8).contains(bubble(frame)))
    }

    func testOversizedLabelIsBoundedByVisibleScreen() {
        let frame = AtlasTooltipLayout.frame(anchor: CGRect(x: 500, y: 400, width: 38, height: 38), size: CGSize(width: 4000, height: 3000), visibleFrame: screen, edge: .below)
        XCTAssertEqual(bubble(frame), screen.insetBy(dx: 8, dy: 8))
    }

    func testLabelStaysInsideASmallWindowAwayFromScreenEdges() {
        let window = CGRect(x: 300, y: 200, width: 980, height: 640)
        let frame = AtlasTooltipLayout.frame(anchor: CGRect(x: 1234, y: 790, width: 38, height: 38), size: size,
                                            visibleFrame: window.intersection(screen), edge: .below)
        XCTAssertEqual(bubble(frame).maxX, min(1272, window.maxX - 8))
        XCTAssertTrue(window.insetBy(dx: 8, dy: 8).contains(bubble(frame)))
    }

    func testBottomSettingsLabelRemainsVerticallyCenteredDespiteShadowMargin() {
        for bottom in [CGFloat(0), 180] {
            let window = CGRect(x: 300, y: bottom, width: 980, height: 640)
            let anchor = CGRect(x: 310, y: bottom + 10, width: 44, height: 44)
            let panel = AtlasTooltipLayout.frame(anchor: anchor, size: size, visibleFrame: window, edge: .right)
            XCTAssertEqual(bubble(panel).midY, anchor.midY)
            XCTAssertEqual(bubble(panel).minX - anchor.maxX, AtlasTooltipLayout.gap)
            XCTAssertTrue(window.insetBy(dx: 8, dy: 8).contains(bubble(panel)))
            XCTAssertLessThan(panel.minY, window.minY)
        }
    }

    func testToolbarLabelUsesTriggerTrailingEdgeWhenCenteringWouldOverflow() {
        let window = CGRect(x: 300, y: 180, width: 980, height: 640)
        for width in [CGFloat(160), 320] {
            let anchor = CGRect(x: 1224, y: 770, width: 38, height: 38)
            let panel = AtlasTooltipLayout.frame(anchor: anchor, size: CGSize(width: width + AtlasPopoverStyle.shadowInset * 2, height: 34 + AtlasPopoverStyle.shadowInset * 2), visibleFrame: window, edge: .below)
            XCTAssertEqual(bubble(panel).maxX, anchor.maxX)
            XCTAssertEqual(anchor.minY - bubble(panel).maxY, AtlasTooltipLayout.gap)
            XCTAssertTrue(window.insetBy(dx: 8, dy: 8).contains(bubble(panel)))
        }
    }

    /// The whole of a name cut off on a photo starts where the name does, and ends where it does at the wall's right edge.
    func testAWholeNameStandsUnderItsBeginning() {
        let window = CGRect(x: 300, y: 180, width: 980, height: 640)
        for (x, leading) in [(CGFloat(500), true), (1190, false)] {
            let name = CGRect(x: x, y: 500, width: 78, height: 17)
            let panel = bubble(AtlasTooltipLayout.frame(anchor: name, size: size, visibleFrame: window, edge: .belowLeading))
            XCTAssertEqual(leading ? panel.minX : panel.maxX, leading ? name.minX : name.maxX)
            XCTAssertEqual(name.minY - panel.maxY, AtlasTooltipLayout.gap)
            XCTAssertTrue(window.insetBy(dx: 8, dy: 8).contains(panel))
        }
        let low = CGRect(x: 500, y: 190, width: 78, height: 17)
        XCTAssertGreaterThan(bubble(AtlasTooltipLayout.frame(anchor: low, size: size, visibleFrame: window, edge: .belowLeading)).minY, low.maxY)
    }

    /// Over the name of a species' page, whose second and scientific names stand right under it; under it only where there is no room above.
    func testATooltipCanStandOverWhatItNames() {
        let window = CGRect(x: 300, y: 180, width: 980, height: 640), name = CGRect(x: 500, y: 500, width: 158, height: 40)
        let panel = bubble(AtlasTooltipLayout.frame(anchor: name, size: size, visibleFrame: window, edge: .aboveLeading))
        XCTAssertEqual(panel.minX, name.minX); XCTAssertEqual(panel.minY - name.maxY, AtlasTooltipLayout.gap)
        let high = CGRect(x: 500, y: 780, width: 158, height: 30)
        XCTAssertLessThan(bubble(AtlasTooltipLayout.frame(anchor: high, size: size, visibleFrame: window, edge: .aboveLeading)).maxY, high.minY)
    }

    /// Only a name that its photo's tag cuts off has a card: the same name on a larger square has none.
    @MainActor func testOnlyANameCutOffIsSaidWhole() {
        func hasCard(_ name: String, side: CGFloat) -> Bool {
            let host = NSHostingView(rootView: Color.gray.overlay(alignment: .bottomLeading) { AtlasPhotoTagFullName(name: name) }.frame(width: side, height: side))
            host.frame = CGRect(x: 0, y: 0, width: side, height: side); host.layoutSubtreeIfNeeded()
            func anchors(_ view: NSView) -> Int { (String(describing: type(of: view)).contains("AnchorView") ? 1 : 0) + view.subviews.reduce(0) { $0 + anchors($1) } }
            return anchors(host) > 0
        }
        XCTAssertFalse(hasCard("黑鸢", side: 84)); XCTAssertFalse(hasCard("Black Kite", side: 84))
        XCTAssertTrue(hasCard("Black-crowned Night Heron", side: 84)); XCTAssertTrue(hasCard("Black-crowned Night Heron", side: 130))
        XCTAssertFalse(hasCard("Black-crowned Night Heron", side: 220))
        XCTAssertTrue(hasCard("マレーシアオオオニサンショウクイ", side: 106))
    }

    func testFloatingMenuOpensBelowAndCentredOnItsTriggerWhenThereIsRoom() {
        let anchor = CGRect(x: 800, y: 800, width: 38, height: 38)
        let size = CGSize(width: 344, height: 208)
        let frame = AtlasFloatingMenuLayout.frame(anchor: anchor, size: size, visibleFrame: screen)
        XCTAssertEqual(frame.midX, anchor.midX)
        XCTAssertEqual(anchor.minY - (frame.maxY - AtlasPopoverStyle.shadowInset), 6)
        XCTAssertTrue(screen.insetBy(dx: 8, dy: 8).contains(frame))
    }

    func testAMenuThatWouldCrossAnEdgeLinesUpWithItsTriggerOnThatSide() {
        let size = CGSize(width: 282 + AtlasPopoverStyle.shadowInset * 2, height: 300)
        // The outings calendar's month button, centred in its column: the chooser is centred under it.
        let month = CGRect(x: 180, y: 800, width: 110, height: 22)
        XCTAssertEqual(AtlasFloatingMenuLayout.frame(anchor: month, size: size, visibleFrame: screen).midX, month.midX)
        // A trigger at the left edge: centring would cross the edge, so the menu starts at the trigger's leading edge.
        let left = CGRect(x: 20, y: 800, width: 80, height: 22)
        XCTAssertEqual(AtlasFloatingMenuLayout.frame(anchor: left, size: size, visibleFrame: screen).minX + AtlasPopoverStyle.shadowInset, left.minX)
        // And at the right edge, its trailing edge.
        let right = CGRect(x: 1350, y: 800, width: 80, height: 22)
        XCTAssertEqual(AtlasFloatingMenuLayout.frame(anchor: right, size: size, visibleFrame: screen).maxX - AtlasPopoverStyle.shadowInset, right.maxX)
    }

    func testFloatingMenuStaysInSmallOffsetWindowAndFlipsAboveWhenNeeded() {
        let window = CGRect(x: 300, y: 200, width: 980, height: 640)
        let size = CGSize(width: 344, height: 208)
        let frame = AtlasFloatingMenuLayout.frame(anchor: CGRect(x: 1234, y: 210, width: 38, height: 38),
                                                 size: size, visibleFrame: window)
        XCTAssertTrue(window.insetBy(dx: 8, dy: 8).contains(frame.insetBy(dx: AtlasPopoverStyle.shadowInset, dy: AtlasPopoverStyle.shadowInset)))
        XCTAssertGreaterThan(frame.minY + AtlasPopoverStyle.shadowInset, 248)
    }

    func testRightEdgeProfileMenuAlignsItsSurfaceRegardlessOfShadowPadding() {
        for origin in [CGFloat(-1800), 0, 300] {
            let window = CGRect(x: origin, y: 200, width: 980, height: 692)
            let anchor = CGRect(x: window.maxX - 212, y: 840, width: 200, height: 38)
            let frame = AtlasFloatingMenuLayout.frame(anchor: anchor, size: CGSize(width: 354, height: 288), visibleFrame: window)
            let surface = frame.insetBy(dx: AtlasPopoverStyle.shadowInset, dy: AtlasPopoverStyle.shadowInset)
            XCTAssertEqual(surface.maxX, anchor.maxX)
            XCTAssertEqual(anchor.minY - surface.maxY, 6)
            XCTAssertTrue(window.insetBy(dx: 8, dy: 8).contains(surface))
            XCTAssertGreaterThan(frame.maxX, window.maxX, "Only the transparent shadow margin may extend outside")
        }
    }

    func testOversizedFloatingSurfaceRemainsInsideWindow() {
        let window = CGRect(x: 300, y: 200, width: 600, height: 500)
        let frame = AtlasFloatingMenuLayout.frame(anchor: CGRect(x: 830, y: 650, width: 54, height: 38), size: CGSize(width: 2000, height: 1800), visibleFrame: window)
        XCTAssertEqual(frame.insetBy(dx: AtlasPopoverStyle.shadowInset, dy: AtlasPopoverStyle.shadowInset), window.insetBy(dx: 8, dy: 8))
    }
}

/// A panel's own button, clicked with real mouse events: every click turns it round, however fast they come.
@MainActor final class FloatingMenuClickTests: XCTestCase {
    private final class Record: ObservableObject { @Published var open = false; var actions = 0 }
    private struct Probe: View {
        @ObservedObject var record: Record
        var body: some View {
            Button { record.actions += 1; record.open.toggle() } label: { Color.gray.frame(width: 60, height: 30).contentShape(.rect) }
                .buttonStyle(.plain)
                .atlasFloatingMenu(isPresented: $record.open, width: 120) { Color.clear.frame(height: 40) }
                .frame(width: 200, height: 200)
        }
    }
    func testAClickOnItsButtonClosesAnOpenPanelHoweverSoonItComes() async throws {
        let record = Record(), host = NSHostingView(rootView: Probe(record: record))
        let window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderBack(nil); defer { window.close() }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(60))
        func click(count: Int = 1, hold: Int) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 100, y: 100), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)))
                try await Task.sleep(for: .milliseconds(hold))
            }
        }
        for hold in [15, 40, 120] {
            for round in 0..<3 {
                try await click(hold: hold)
                XCTAssertTrue(record.open, "opens, hold \(hold), round \(round)")
                try await click(count: 2, hold: hold)
                XCTAssertFalse(record.open, "closes, hold \(hold), round \(round)")
                XCTAssertNil(window.childWindows?.first { $0.isVisible })
            }
        }
        // The closing clicks belonged to the panel: the button saw only those that opened it.
        XCTAssertEqual(record.actions, 9)
    }
}
