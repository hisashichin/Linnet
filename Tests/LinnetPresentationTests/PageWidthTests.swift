@testable import LinnetCore
import SwiftUI
import XCTest

/// A page laid out in widths taken from its own follows the window both ways.
@MainActor final class PageWidthTests: XCTestCase {
    private final class Given { var width: CGFloat = 0 }
    private struct Page: View {
        let given: Given
        @State private var width: CGFloat = 900
        var body: some View {
            ScrollView { HStack(spacing: 0) { Color.red.frame(width: width - 300, height: 200); Color.blue.frame(width: 300, height: 200) }.frame(maxWidth: .infinity, alignment: .topLeading) }
                .atlasGivenWidth { width = $0; given.width = $0 }
        }
    }
    func testAPageGrowsAndShrinksWithTheWindow() {
        let given = Given(), host = NSHostingView(rootView: Page(given: given)), window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        host.sizingOptions = []; window.contentView = host; window.orderFrontRegardless(); defer { window.orderOut(nil) }
        for width in [CGFloat(900), 1500, 900, 1200, 700] {
            window.setContentSize(CGSize(width: width, height: 400)); host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(given.width, width, accuracy: 0.5)
        }
    }
}
