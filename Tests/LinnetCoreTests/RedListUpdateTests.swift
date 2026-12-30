@testable import LinnetCore
import XCTest

/// Bringing the app's table of the Red List's birds up to date from the archive IUCN gives out.
final class RedListUpdateTests: XCTestCase {
    private let table = RedListTable(version: "2026-1", published: "2026-07-28", source: "IUCN (2026). Version 2026-1. Downloaded on 2026-07-28.", license: "CC BY 4.0",
                                     own: [["aaaa1", "Avis prima", "LC", "1/10"], ["bbbb1", "Avis nova", "NT", "2/20", "Vetus nova"], ["cccc1", "Avis lapsa", "LC", "3/30"], ["dddd1", "Avis tarda", "LC", "4/40"]],
                                     within: [["eeee1", "Avis filia", "LC", "1/10", "Avis prima"], ["ffff1", "Avis soror", "LC", "1/10", "Avis prima"]],
                                     none: [["gggg1", "Avis sola"], ["hhhh1", "Avis ignota"]], others: [["Avis alia", "VU", "5/50"]], also: ["Vetus nova": "bbbb1", "Avis redux": "aaaa1"])
    private func bird(_ name: String, _ category: String, _ page: String) -> RedListArchive.Bird { .init(name: name, category: category, page: page) }

    /// Found by its number whatever it is called now; taken up when the Red List begins to assess it, or counts it under another.
    func testBirdsKeepTheirPlaceWhateverChanges() {
        let archive = RedListArchive(version: "2026-2", published: "2026-12-10", birds: [
            1: bird("Avis prima", "VU", "1/11"), 2: bird("Tertius nova", "NT", "2/21"), 5: bird("Avis alia", "EN", "5/51"),
            6: bird("Avis filia", "EN", "6/60"), 7: bird("Avis sola", "DD", "7/70"), 8: bird("Avis redux", "LC", "8/80"), 9: bird("Avis recens", "CR", "9/90")], synonyms: ["Avis lapsa": [1]])
        let new = table.updated(with: archive)
        XCTAssertEqual(new.version, "2026-2"); XCTAssertEqual(new.published, "2026-12-10"); XCTAssertEqual(new.source, "IUCN (2026). Version 2026-2. Downloaded on 2026-12-10.")
        XCTAssertEqual(new.own, [["aaaa1", "Avis prima", "VU", "1/11"], ["bbbb1", "Avis nova", "NT", "2/21", "Tertius nova"], ["dddd1", "Avis tarda", "LC", "4/40"],
                                 ["eeee1", "Avis filia", "EN", "6/60"], ["gggg1", "Avis sola", "DD", "7/70"]], "one the archive does not know stays")
        XCTAssertEqual(new.within, [["cccc1", "Avis lapsa", "VU", "1/11", "Avis prima"], ["ffff1", "Avis soror", "VU", "1/11", "Avis prima"]])
        XCTAssertEqual(new.none, [["hhhh1", "Avis ignota"]])
        XCTAssertEqual(new.others.map { $0[0] }, ["Avis alia", "Avis recens", "Avis redux"])
        let birds = RedListBirds(new)
        func category(_ name: String, code: String? = nil) -> String? { if case .own(let s) = birds.answer(IUCNSpecies(name, code: code)) { s.category } else { nil } }
        XCTAssertEqual(category("Vetus nova"), "NT"); XCTAssertEqual(category("Tertius nova"), "NT"); XCTAssertEqual(category("Whatever nova", code: "bbbb1"), "NT")
        XCTAssertEqual(category("Avis redux"), "LC", "a bird of its own again, no longer another's name"); XCTAssertEqual(category("Avis recens"), "CR")
        XCTAssertEqual(new.updated(with: archive), new, "twice is as once")
    }

    private func archive(_ change: (inout [String: String]) -> Void = { _ in }) throws -> Data {
        func taxon(_ id: String, _ whole: String, _ group: String, _ genus: String, _ word: String, _ status: String, _ accepted: String, _ page: String) -> String {
            [id, whole, "ANIMALIA", group.isEmpty ? "" : "CHORDATA", group, "", "", genus, word, "", group.isEmpty ? "" : "species", "", status, accepted, "", page].joined(separator: "\t")
        }
        var files = ["eml.xml": "<eml><pubDate>\n  2026-12-10\n</pubDate><citation>IUCN (Version 2026-12-10). Version 2026-2. https://www.iucnredlist.org</citation></eml>",
                     "taxon.txt": [taxon("1", "Avis prima L., 1758", "AVES", "Avis", "prima", "accepted", "1", "https://www.iucnredlist.org/species/1/11"),
                                   taxon("3", "Lupus lupus L., 1758", "MAMMALIA", "Lupus", "lupus", "accepted", "3", "https://www.iucnredlist.org/species/3/31"),
                                   taxon("1_1", "Avis lapsa Gmelin, 1789", "", "", "", "synonym", "1", ""), taxon("1_2", "Avis prima minor Bechstein", "", "", "", "synonym", "1", ""),
                                   taxon("3_1", "Canis lupus L.", "", "", "", "synonym", "3", ""), taxon("2", "Avis últïma Sclater", "AVES", "Avis", "última", "accepted", "2", "https://www.iucnredlist.org/species/2/21")].joined(separator: "\n") + "\n",
                     "distribution.txt": ["1\t\tGlobal\tx\t\tVulnerable\tPresent", "1\t\tEurope\tx\t\tLeast Concern\tPresent", "3\t\tGlobal\tx\t\tLeast Concern\tPresent", "2\t\tGlobal\tx\t\tExtinct in the Wild\tPresent"].joined(separator: "\n"),
                     "vernacularname.txt": "1\teng\tFirst Bird\ttrue"]
        change(&files)
        let folder = TestFolder.url.appendingPathComponent("redlist-" + UUID().uuidString, isDirectory: true); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in files { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        let tool = Process(); tool.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); tool.currentDirectoryURL = folder; tool.arguments = ["-q", "all.zip"] + files.keys.sorted(); try tool.run(); tool.waitUntilExit()
        return try Data(contentsOf: folder.appendingPathComponent("all.zip"))
    }
    func testTheArchiveIsReadForItsBirds() throws {
        let read = try RedListArchive(zip: try archive(), least: 2)
        XCTAssertEqual(read.version, "2026-2"); XCTAssertEqual(read.published, "2026-12-10"); XCTAssertEqual(Set(read.birds.keys), [1, 2])
        XCTAssertEqual(read.birds[1]?.name, "Avis prima"); XCTAssertEqual(read.birds[1]?.category, "VU", "the global one"); XCTAssertEqual(read.birds[1]?.page, "1/11")
        XCTAssertEqual(read.birds[2]?.name, "Avis última"); XCTAssertEqual(read.birds[2]?.category, "EW")
        XCTAssertEqual(read.synonyms, ["Avis lapsa": [1]], "no subspecies, no mammal")
    }
    /// Half a file, another file, or a category nobody knows: nothing is taken from it.
    func testAnArchiveThatIsNotWholeIsRefused() throws {
        XCTAssertThrowsError(try RedListArchive(zip: try archive()), "two birds are not the Red List")
        XCTAssertThrowsError(try RedListArchive(zip: try archive { $0["distribution.txt"] = "1\t\tGlobal\tx\t\tVulnerable\tPresent" }, least: 1))
        XCTAssertThrowsError(try RedListArchive(zip: try archive { $0["distribution.txt"]! = $0["distribution.txt"]!.replacingOccurrences(of: "Vulnerable", with: "Rather Rare") }, least: 1))
        XCTAssertThrowsError(try RedListArchive(zip: try archive { $0["taxon.txt"] = nil }, least: 1)); XCTAssertThrowsError(try RedListArchive(zip: try archive { $0["eml.xml"] = "<html>" }, least: 1))
        let whole = try archive(); XCTAssertThrowsError(try RedListArchive(zip: whole.prefix(whole.count / 2), least: 1)); XCTAssertThrowsError(try RedListArchive(zip: Data("<html>".utf8), least: 1))
    }
    func testTheDayItWasPublished() throws {
        XCTAssertEqual(try RedListArchive.published(in: Data(#"{"title":"The IUCN Red List","pubDate":"2026-07-28T00:00:00.000+00:00","version":null}"#.utf8)), "2026-07-28")
        for wrong in [#"{"pubDate":"soon"}"#, #"{"title":"x"}"#, "[]", "<html>"] { XCTAssertThrowsError(try RedListArchive.published(in: Data(wrong.utf8)), wrong) }
    }
    /// The archive the app's table was made from (it stays on the Mac it was made on) gives that table again.
    func testTheRealArchiveGivesTheAppsOwnTable() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(), zip = root.appendingPathComponent("ThirdParty/IUCN/IUCN-Red-List-2026-1.zip")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: zip.path), "the archive is not in the repository")
        let mine = try JSONDecoder().decode(RedListTable.self, from: Data(contentsOf: root.appendingPathComponent("Sources/LinnetApp/Resources/red-list-birds.json")))
        let new = mine.updated(with: try RedListArchive(zip: try Data(contentsOf: zip)))
        XCTAssertEqual(new.version, mine.version); XCTAssertEqual(new.published, mine.published); XCTAssertEqual(new.also, mine.also)
        for (a, b) in [(new.own, mine.own), (new.within, mine.within), (new.none, mine.none), (new.others, mine.others)] { XCTAssertEqual(Set(a), Set(b)); XCTAssertEqual(a.count, b.count) }
    }
}
