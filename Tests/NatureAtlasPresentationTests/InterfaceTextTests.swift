import NatureAtlasCore
import XCTest

/// The words of the interface: every name looked up has its text, and one thing is called by one word throughout.
final class InterfaceTextTests: XCTestCase {
    private let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
    private func swiftFiles() throws -> [(name: String, text: String)] {
        let walker = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        return try walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// A species is named in the language chosen in 设置 on every page: a page with an order of languages of its own showed
    /// Chinese names in the English interface.
    func testNoPageHasItsOwnOrderOfNameLanguages() throws {
        for file in try swiftFiles() where file.name != "ArchiveRecords.swift" { XCTAssertFalse(file.text.contains("displayName(preferredLanguages"), file.name) }
    }

    /// Names put together when shown ("experience.appearance." + …) are not found by looking for the whole name in the code.
    func testEveryNameLookedUpHasItsText() throws {
        let file = sources.appendingPathComponent("NatureAtlasApp/Resources/zh-Hans.lproj/Localizable.strings")
        let table = try XCTUnwrap(NSDictionary(contentsOf: file) as? [String: String])
        var needed = Set(["system", "light", "dark"].map { "experience.appearance." + $0 } + ["name", "code", "alias"].map { "validation." + $0 }
            + ["dashboard", "outings", "species", "photos", "statistics", "inbox"].map { "nav." + $0 })
        for match in try swiftFiles().flatMap({ $0.text.matches(of: /L10n\.text\("([A-Za-z.]+)"\)/) }) { needed.insert(String(match.1)) }
        XCTAssertEqual(needed.filter { (table[$0] ?? "").isEmpty }.sorted(), [])
    }

    func testOneThingIsCalledByOneWord() throws {
        let retired = ["原片总目录": "原片文件夹", "令牌": "密钥", "档案选择": "切换成员", "官方名称表": "eBird 分类表", "回滚": "未导入", "来源行": "行", "来源字段": "内容"]
        for (name, text) in try swiftFiles() {
            for (old, new) in retired where text.contains(old) { XCTFail("\(name): “\(old)”改用“\(new)”") }
        }
    }

    // MARK: The other languages

    override func tearDown() { InterfaceLanguage.use(.chinese) }

    private func translations() throws -> Data { try Data(contentsOf: sources.appendingPathComponent("NatureAtlasApp/Resources/Translations.json")) }
    private func rows() throws -> [String: [String]] {
        try JSONDecoder().decode([String: [[String]]].self, from: translations()).values.joined().reduce(into: [:]) { table, row in
            XCTAssertNil(table[row[0]], "“\(row[0])”列了两次"); table[row[0]] = Array(row.dropFirst())
        }
    }

    func testEveryTextHasItsEnglishAndJapanese() throws {
        let table = try rows()
        var missing: [String] = []
        for (name, text) in try swiftFiles() {
            for literal in SourceText.literals(in: text) where literal.looked {
                if table[literal.key] == nil, !table.keys.contains(where: { $0.hasPrefix(literal.key + "|") }) { missing.append("\(name): \(literal.key)") }
            }
        }
        let strings = sources.appendingPathComponent("NatureAtlasApp/Resources/zh-Hans.lproj/Localizable.strings")
        for text in (try XCTUnwrap(NSDictionary(contentsOf: strings) as? [String: String])).values where table[text] == nil { missing.append(text) }
        for text in Array(LifeDexOrderNames.chinese.values) + Array(LifeDexFamilyNames.chinese.values) + MemberFolders.Kind.allCases.map(\.rawValue) where table[text] == nil { missing.append(text) }
        XCTAssertEqual(missing.sorted(), [])
    }
    /// Chinese outside `L("…")` would stay Chinese in the other languages. Those listed are saved values, or words of one language.
    func testNoChineseIsLeftOutOfTheTranslations() throws {
        let allowed = ["AppModel+Experience.swift", "LanguageChoice.swift", "TaxonMappingRow.swift", "PhotoTimeline.swift", "TaxonomyNamesView.swift", "MemberFolders.swift", "SetupPictures.swift", "SetupView.swift",
                       "LocationNames.swift", "LifeDexBrowserModel.swift", "LifeDexDetailView.swift", "LifeDexPresentation.swift", "EBirdCSVLayout.swift", "PhotoSearch.swift", "PinyinName.swift", "AtlasTypesetting.swift", "LifeDexEvidenceQuery.swift"]
        var left: [String] = []
        for (name, text) in try swiftFiles() where !allowed.contains(name) {
            left += SourceText.literals(in: text).filter { !$0.looked && $0.key.contains(/[\u{3400}-\u{9FFF}]/) }.map { "\(name): \($0.key)" }
        }
        XCTAssertEqual(left, [])
    }
    /// A value left out, or one that is not there, would be a hole in the sentence.
    func testTranslationsKeepTheValues() throws {
        func values(_ text: String) -> Set<Substring> { Set(text.matches(of: /\{(\d+)/).map(\.1)) }
        for (key, languages) in try rows() {
            XCTAssertEqual(languages.count, 2, key)
            for text in languages {
                XCTAssertEqual(values(text), values(key), "\(key) → \(text)")
                XCTAssertFalse(text.isEmpty, key)
            }
            XCTAssertFalse(languages[0].contains(/[\u{3400}-\u{9FFF}]/), languages[0])
        }
    }
    func testANumberTakesItsCommaFromFiveDigitsOn() throws {
        XCTAssertEqual([0, 934, 1347, 9999, 10_000, 12_480, 296_420, 1_000_000, -25_300].map(\.grouped), ["0", "934", "1347", "9999", "10,000", "12,480", "296,420", "1,000,000", "-25,300"])
        try InterfaceLanguage.load(translations())
        XCTAssertEqual(L("\(296_420) 张"), "296,420 张"); XCTAssertEqual(L("\(2026) 年"), "2026 年")
        InterfaceLanguage.use(.english); XCTAssertEqual(L("\(12_480) 张"), "12,480 photos"); XCTAssertEqual(L("\(1) 张"), "1 photo")
        InterfaceLanguage.use(.japanese); XCTAssertEqual(L("\(12_480) 张"), "12,480 枚")
    }
    @MainActor func testSentencesPutTheirValuesWhereTheirLanguageHasThem() throws {
        try InterfaceLanguage.load(translations())
        func day() -> String { OutingText.dated(OutingText.full("2026-12-02"), OutingText.weekday("2026-12-02")) }
        XCTAssertEqual(day(), "2026年12月2日 · 周三"); XCTAssertEqual(L("\(1) 张"), "1 张")
        InterfaceLanguage.use(.english)
        XCTAssertEqual(day(), "Wed, Dec 2, 2026"); XCTAssertEqual(OutingText.month("2026-12"), "December 2026")
        XCTAssertEqual([1, 3].map { L("\($0) 张") }, ["1 photo", "3 photos"])
        XCTAssertEqual([1, 12].map { L("确认此 \($0) 张均为\("Mallard")") }, ["Confirm This Photo as Mallard", "Confirm These 12 Photos as Mallard"])
        XCTAssertEqual(L("次出行", as: "one"), "outing"); XCTAssertEqual(L("次出行", as: nil), "outings")
        InterfaceLanguage.use(.japanese)
        XCTAssertEqual(day(), "2026年12月2日（水）"); XCTAssertEqual(L(text: "JP-13"), "東京都"); XCTAssertEqual(L(text: "鹭科"), "サギ科")
        XCTAssertEqual(L("没有译文的一句 \(7)"), "没有译文的一句 7", "a text without a translation shows as it was written")
    }
    func testTheLanguageIsTheOneChosenElseTheMacsOwn() {
        func opening(_ chosen: String?, settings: String? = nil, used: Bool = false, _ system: [String]) -> InterfaceLanguage { .opening(chosen: chosen, systemSettings: settings, usedBefore: used, system: system) }
        XCTAssertEqual(opening("ja", settings: "ja", used: true, ["en-US"]), .japanese)
        XCTAssertEqual(opening("ja", used: true, ["en-US"]), .japanese)
        XCTAssertEqual(opening("ja", settings: "en", used: true, ["ja-JP"]), .english, "changed for this app in 系统设置")
        XCTAssertEqual(opening(nil, used: true, ["ja-JP"]), .chinese, "a library in use before there was a choice keeps Chinese")
        XCTAssertEqual(opening(nil, ["ja-JP", "en"]), .japanese)
        XCTAssertEqual(opening(nil, ["zh-Hant-TW"]), .chinese)
        XCTAssertEqual(opening(nil, ["fr-FR", "de"]), .english)
    }

    func testPlaceNamesStandInTheInterfacesOrder() {
        func parts(_ name: String, _ language: InterfaceLanguage = .chinese) -> [String?] { let p = locationNameParts(name, language: language); return [p.primary, p.secondary] }
        XCTAssertEqual(parts("北浜市--青葉公園(Kitahama--Aoba Park)"), ["北浜市--青葉公園", "Kitahama--Aoba Park"])
        XCTAssertEqual(parts("北浜市--青葉公園(Kitahama--Aoba Park)", .japanese), ["北浜市--青葉公園", "Kitahama--Aoba Park"])
        XCTAssertEqual(parts("北浜市--青葉公園(Kitahama--Aoba Park)", .english), ["Kitahama--Aoba Park", "北浜市--青葉公園"])
        XCTAssertEqual(parts("南湖植物园（South Lake Botanical Garden (SLBG)）", .english), ["South Lake Botanical Garden (SLBG)", "南湖植物园"])
        XCTAssertEqual(parts("North Pond Park (general area)", .english), ["North Pond Park (general area)", nil])
        XCTAssertEqual(parts("青葉公園（東側）", .english), ["青葉公園（東側）", nil])
        XCTAssertEqual(parts("North  Pond   Park"), ["North Pond Park", nil])
    }
}

/// The string literals of a source file, as `L` reads them: "已复制 \(n) 张" is "已复制 {0} 张". Those inside an interpolation
/// are read too; comments, raw strings and multi-line ones are passed over.
private enum SourceText {
    struct Literal { let key: String; let looked: Bool }
    static func literals(in text: String) -> [Literal] { var reader = Reader(text: Array(text)); reader.read(until: nil); return reader.found }

    private struct Reader {
        let text: [Character]
        var at = 0, found: [Literal] = []
        func starts(_ word: String) -> Bool { at + word.count <= text.count && Array(text[at..<(at + word.count)]) == Array(word) }
        mutating func read(until end: Character?) {
            var depth = 0
            while at < text.count {
                let character = text[at]
                if starts("//") { while at < text.count, text[at] != "\n" { at += 1 }; continue }
                if starts("#\"") { at += 2; while at < text.count, !starts("\"#") { at += 1 }; at += 2; continue }
                if starts("\"\"\"") { at += 3; while at < text.count, !starts("\"\"\"") { at += 1 }; at += 3; continue }
                if character == "\"" { literal(); continue }
                if character == "(" { depth += 1 } else if character == ")" { if depth == 0, end == ")" { at += 1; return }; depth -= 1 }
                at += 1
            }
        }
        mutating func literal() {
            let looked = at >= 2 && text[at - 1] == "(" && text[at - 2] == "L" && (at == 2 || !(text[at - 3].isLetter || text[at - 3].isNumber || text[at - 3] == "_"))
            at += 1
            var key = "", values = 0
            while at < text.count, text[at] != "\"" {
                guard text[at] == "\\" else { key.append(text[at]); at += 1; continue }
                at += 1
                switch text[at] {
                case "(": at += 1; key += "{\(values)}"; values += 1; read(until: ")"); continue
                case "n": key += "\n"
                case "t": key += "\t"
                case "u": while text[at] != "}" { at += 1 }
                default: key.append(text[at])
                }
                at += 1
            }
            at += 1
            found.append(Literal(key: key, looked: looked))
        }
    }
}
