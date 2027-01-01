import Foundation
import LinnetCore
import XCTest

/// 反馈问题 opens a form that is there, in the language of the interface, with the version and the Mac in its fields and nothing else.
final class FeedbackFormTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testEachLanguageHasItsFormWithTheFieldsTheAppFillsIn() throws {
        let places = ["Scripts/PublicEdition/overlay/.github/ISSUE_TEMPLATE", ".github/ISSUE_TEMPLATE"].map { root.appendingPathComponent($0) }
        let forms = try XCTUnwrap(places.first { FileManager.default.fileExists(atPath: $0.path) })
        var seen = Set<String>()
        for language in InterfaceLanguage.allCases {
            let url = try XCTUnwrap(FeedbackForm.url(language, version: "1.4.2", system: "macOS 27.3.1, Apple M3 Pro")), parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            XCTAssertEqual(parts.host, FeedbackForm.site); XCTAssertEqual(parts.path, "/hisashichin/Linnet/issues/new")
            let items = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            XCTAssertEqual(Set(items.keys), ["template", "version", "system"], "nothing else is told")
            XCTAssertEqual(items["version"], "1.4.2"); XCTAssertEqual(items["system"], "macOS 27.3.1, Apple M3 Pro")
            let name = try XCTUnwrap(items["template"]), form = try String(contentsOf: forms.appendingPathComponent(name), encoding: .utf8); seen.insert(name)
            for field in ["version", "system"] { XCTAssertTrue(form.contains("\n    id: \(field)\n"), "\(name): \(field)") }
        }
        XCTAssertEqual(seen.count, InterfaceLanguage.allCases.count, "one for each")
    }
    func testSignsInTheNameOfAChipArriveAsTheyAre() throws {
        let url = try XCTUnwrap(FeedbackForm.url(.english, version: "1.4.2", system: "macOS 26.1, Intel(R) Core(TM) i7 + & = #"))
        XCTAssertFalse(url.absoluteString.contains("+")); XCTAssertNil(url.fragment)
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.last?.value, "macOS 26.1, Intel(R) Core(TM) i7 + & = #")
    }
    func testThisMacIsNamed() { XCTAssertNotNil(FeedbackForm.system.wholeMatch(of: /macOS \d+\.\d+(\.\d+)?, .+/), FeedbackForm.system) }
}
