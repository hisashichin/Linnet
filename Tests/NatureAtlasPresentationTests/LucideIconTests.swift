import SwiftUI
import XCTest

/// Every icon in the app is a Lucide icon: no SF Symbols, and every name asked of `AtlasIcon` has a
/// Lucide asset behind it.
final class LucideIconTests: XCTestCase {
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }
    private func sources() throws -> [(String, String)] {
        let base = root.appendingPathComponent("Sources/NatureAtlasApp")
        let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    func testNoSFSymbolsAnywhere() throws {
        for (name, text) in try sources() {
            for pattern in ["Image(systemName:", "systemImage:", "systemSymbolName:"] {
                XCTAssertFalse(text.contains(pattern), "\(name) still uses an SF Symbol (\(pattern))")
            }
        }
    }

    /// Seven sizes: 10 the arrows in a button, 12 a small button's, 15 rows and menus, 18 the toolbar and the rail, 22 a
    /// step's or a card's state, 28 and 36 where a side panel or a page is empty.
    func testIconsComeInSevenSizes() throws {
        let size = try NSRegularExpression(pattern: #"AtlasIcon\(symbol:[^\n]*?size: ([0-9.]+)(?=[),])"#)
        for (name, text) in try sources() {
            for match in size.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let value = String(text[Range(match.range(at: 1), in: text)!])
                XCTAssertTrue(["10", "12", "15", "18", "22", "28", "36"].contains(value), "\(name): an icon of \(value)")
            }
        }
    }

    /// A tag's corner runs parallel to its photo's: that much smaller as it stands inside.
    @MainActor func testATagsCornerRunsParallelToThePhotos() {
        for radius in [AtlasStyle.Radius.card, AtlasStyle.Radius.thumbnail] {
            XCTAssertEqual(AtlasPhotoTag<EmptyView>.corner(on: radius) + AtlasPhotoTag<EmptyView>.inset(on: radius), radius)
        }
        XCTAssertEqual(AtlasPhotoTag<EmptyView>.inset(on: AtlasStyle.Radius.card), 6); XCTAssertEqual(AtlasPhotoTag<EmptyView>.inset(on: AtlasStyle.Radius.thumbnail), 3)
        XCTAssertEqual(AtlasPhotoTag<EmptyView>.corner(on: AtlasStyle.Radius.photo), AtlasStyle.Radius.mark, "a wall square's corner is too small to follow")
    }

    /// The arrow leads to another page. What is done where one stands never carries it.
    func testOnlyWhatLeadsOnCarriesTheArrow() throws {
        let stay = ["暂停处理", "继续处理", "开始处理", "重新扫描", "清除筛选", "继续检查", "以文件为准", "采纳", "撤销", "停止", "导入 eBird 清单", "添加原片", "添加成片"]
        for (name, text) in try sources() {
            for line in text.split(separator: "\n") where line.contains("AtlasTintedButtonStyle(") && line.contains("symbol: \"arrow.right\"") {
                for title in stay { XCTAssertFalse(line.contains("Button(L(\"\(title)\")"), "\(name): “\(title) →”") }
            }
        }
    }

    @MainActor func testEveryIconNameHasALucideAsset() throws {
        let assets = root.appendingPathComponent("Sources/NatureAtlasApp/Resources/NavigationIcons.xcassets")
        let literal = try NSRegularExpression(pattern: #"(?:AtlasIcon\(symbol:|atlasIcon:|symbol:|icon:)\s*"([a-z0-9.]+)""#)
        // A name chosen by a condition (`symbol: up ? "arrow.up" : "arrow.down"`): both branches must exist.
        let ternary = try NSRegularExpression(pattern: #"(?:AtlasIcon\(symbol:|atlasIcon:|symbol:|icon:)[^,\n"]*\?\s*"([a-z0-9.]+)"\s*:\s*"([a-z0-9.]+)""#)
        var used = Set<String>()
        for (_, text) in try sources() {
            for pattern in [literal, ternary] {
                for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    for group in 1..<match.numberOfRanges {
                        if let range = Range(match.range(at: group), in: text) { used.insert(String(text[range])) }
                    }
                }
            }
        }
        XCTAssertTrue(used.isSuperset(of: ["arrow.up", "arrow.down", "star.fill", "chevron.up"]), "the ternary names are read")
        XCTAssertFalse(used.isEmpty)
        for name in used.sorted() {
            guard let asset = AtlasIcon.assetName(name) else { XCTFail("“\(name)” has no Lucide icon"); continue }
            XCTAssertTrue(FileManager.default.fileExists(atPath: assets.appendingPathComponent(asset + ".imageset").path), "\(name) → \(asset) is missing")
        }
        for (name, asset) in AtlasIcon.knownSymbols.map({ ($0, AtlasIcon.assetName($0)!) }) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: assets.appendingPathComponent(asset + ".imageset").path), "\(name) → \(asset) is missing")
        }
    }
}
