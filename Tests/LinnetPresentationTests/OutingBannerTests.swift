import AppKit
import LinnetCore
import SwiftUI
import XCTest

/// The outing banner's height follows the page's width only, so every outing is as tall in one window.
final class OutingBannerTests: XCTestCase {
    func testHeightGrowsWithTheWidthBetweenItsLimits() {
        XCTAssertEqual(OutingBannerFrame.height(for: 600), 250)
        XCTAssertEqual(OutingBannerFrame.height(for: 803), 250)
        XCTAssertEqual(OutingBannerFrame.height(for: 1000), 311)
        XCTAssertEqual(OutingBannerFrame.height(for: 1315), 360)
        XCTAssertEqual(OutingBannerFrame.height(for: 2400), 360)
    }
}

/// 封面和裁切 opened and saved: the picture starts as the app itself cuts it, and what is saved is what the frame shows.
@MainActor
final class CoverEditorTests: XCTestCase {
    /// "还有 N 张" counts pictures, not rows of an even height: four to a row, one of thirteen left under the line.
    func testThePicturesStillBelowAreCounted() {
        let width: CGFloat = 318, side = (width - 6 - 18) / 4, bottom = 3 + 26 + side * 3 + 12
        XCTAssertEqual(CoverEditor.hidden(under: bottom, width: width, sections: [0, 13]), 1); XCTAssertEqual(CoverEditor.hidden(under: bottom, width: width, sections: [0, 25]), 13)
        XCTAssertEqual(CoverEditor.hidden(under: bottom - 10, width: width, sections: [0, 13]), 5, "a row cut off is not seen yet"); XCTAssertEqual(CoverEditor.hidden(under: 1000, width: width, sections: [2, 9]), 0)
        // 成片 above take a row and a heading of their own.
        XCTAssertEqual(CoverEditor.hidden(under: 3 + 26 + side, width: width, sections: [2, 9]), 9); XCTAssertEqual(CoverEditor.hidden(under: 3 + 26 + side + 16 + 26 + side, width: width, sections: [2, 9]), 5)
    }

    func testAnUntouchedPictureIsSavedAsTheAppCutsIt() async throws {
        let folder = TestFolder.url.appendingPathComponent("CoverEditor-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("DSC_0001.jpg"), width = 1200, height = 800
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil)); CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), nil); XCTAssertTrue(CGImageDestinationFinalize(target))
        let own = CGRect(x: 0.5, y: 0.25, width: 1.0 / 3, height: 0.5), chosen = CoverCrop(x: 0, y: 0, width: 1.0 / 6, height: 0.25, aspect: 1.5)
        // The app's own cut; the cut chosen before; and that one no longer fitting, since the picture has another shape now.
        for (crop, expected) in [(nil, own), (chosen, chosen.rect), (CoverCrop(x: 0, y: 0, width: 0.5, height: 0.5, aspect: 1), own)] as [(CoverCrop?, CGRect)] {
            var saved: [CoverChoice?] = []
            let subject = CoverEditor.Subject(title: "TEST", subtitle: "TEST", works: [], originals: [.init(key: "one", url: file)], current: crop.map { CoverChoice(picture: .original("one"), crop: $0) }, isChosen: crop != nil, automatic: .original("one"), ownCut: { _ in own }) { choice, _ in saved.append(choice) }
            let host = NSHostingView(rootView: CoverEditor(subject: subject).environmentObject(AppModel())), size = host.fittingSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host; window.orderBack(nil); defer { window.close() }
            // 保存 at the lower right, once the picture is read.
            for _ in 0..<60 where saved.isEmpty {
                try await Task.sleep(for: .milliseconds(50)); host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: size.width - 46, y: 30), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            XCTAssertEqual(saved.count, 1); let choice = try XCTUnwrap(saved.first ?? nil), cut = try XCTUnwrap(choice.crop).rect; XCTAssertEqual(choice.picture, .original("one"))
            for (a, b) in [(cut.minX, expected.minX), (cut.minY, expected.minY), (cut.width, expected.width), (cut.height, expected.height)] { XCTAssertEqual(a, b, accuracy: 0.002) }
        }
    }
}
