import SwiftUI
import XCTest

/// What each colour means (the user's rule, 2026-12-25; 设计规范 "颜色"): red what failed or is taken away, amber what waits
/// for the person, blue what is chosen, leads on, is whole or is one's own data, grey the rest. The same button has the
/// same colour on every page.
final class ColorRuleTests: XCTestCase {
    private func sources() throws -> [(name: String, line: Int, text: String)] {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NatureAtlasApp")
        let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertGreaterThan(files.count, 100)
        return try files.flatMap { file in
            try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { (file.lastPathComponent, $0.offset + 1, String($0.element)) }
        }
    }

    @MainActor func testAPillsColourFollowsFromWhatItDoes() {
        for symbol in ["arrow.right", "arrow.up.right", "chevron.left"] { XCTAssertEqual(AtlasTintedButtonStyle.tint(.plain, symbol: symbol), AtlasStyle.Palette.blue, symbol) }
        for symbol in [nil, "chevron.down", "chevron.up", "xmark", "arrow.clockwise", "arrow.uturn.backward", "stop.fill"] { XCTAssertEqual(AtlasTintedButtonStyle.tint(.plain, symbol: symbol), AtlasStyle.Palette.plain, symbol ?? "none") }
        XCTAssertEqual(AtlasTintedButtonStyle.tint(.pending, symbol: "arrow.right"), AtlasStyle.Palette.amber, "what waits comes before where it leads")
        XCTAssertEqual(AtlasTintedButtonStyle.tint(.main, symbol: nil), AtlasStyle.Palette.blue)
        XCTAssertEqual(AtlasStyle.Palette.text(on: AtlasStyle.Palette.plain), AtlasStyle.Palette.plain)
    }

    /// What opens, folds or is cleared in place never says it is the page's main action: it would be blue on that page alone.
    func testWhatOpensInPlaceIsNowhereAMainAction() throws {
        for (name, line, text) in try sources() where text.contains("AtlasTintedButtonStyle(") && text.contains(".main") {
            for mark in ["chevron.down", "chevron.up", "xmark"] { XCTAssertFalse(text.contains(mark), "\(name):\(line)") }
        }
    }

    /// Half the pages wrote what failed in red, the other half in amber.
    func testWhatFailedIsRedOnEveryPage() throws {
        for (name, line, text) in try sources() where text.contains("Text(error)") || text.contains("text: error)") { XCTAssertFalse(text.contains("amber"), "\(name):\(line)") }
    }

    func testARecordOnlyNotedDownIsGrey() {
        for status in ["inserted", "updated"] { XCTAssertEqual(CSVLogFilter.tone(status), .neutral, status) }
        XCTAssertEqual(CSVLogFilter.tone("failed"), .error); XCTAssertEqual(CSVLogFilter.tone("conflict"), .attention); XCTAssertNil(CSVLogFilter.tone("duplicate"))
        XCTAssertEqual(JPEGLogFilter.tone("ready"), .neutral); XCTAssertEqual(JPEGLogFilter.tone("failed"), .error)
    }
}
