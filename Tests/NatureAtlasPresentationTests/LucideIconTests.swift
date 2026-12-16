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
