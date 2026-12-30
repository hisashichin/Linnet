@testable import LinnetCore
import XCTest

/// What the app's table of the Red List's birds says of a species.
final class IUCNStatusTests: XCTestCase {
    func testCategoriesAreGradedByHowGraveTheyAre() {
        let graded = ["LC", "NT", "VU", "EN", "CR", "EW", "EX"].compactMap(IUCNStatus.severity)
        XCTAssertEqual(graded, graded.sorted()); XCTAssertEqual(graded.count, 7)
        XCTAssertNil(IUCNStatus.severity("DD")); XCTAssertNil(IUCNStatus.severity("NE")); XCTAssertFalse(IUCNStatus(category: "NE").isAssessed)
    }
    func testOnlyAPlainNameOfTwoWordsIsLookedFor() {
        XCTAssertEqual(RedListBirds.binomial(" ardea  ALBA "), "Ardea alba"); XCTAssertEqual(RedListBirds.binomial("Falco x-us"), "Falco x-us")
        for other in ["Ardea", "Ardea alba modesta", "Ardea sp.", "", "Ardea alba/cinerea"] { XCTAssertNil(RedListBirds.binomial(other), other) }
    }

    private func table() throws -> RedListBirds {
        try RedListBirds(data: Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LinnetApp/Resources/red-list-birds.json")))
    }
    private func own(_ answer: RedListBirds.Answer) -> IUCNStatus? { if case .own(let status) = answer { status } else { nil } }

    /// The table that comes with the app: a bird is found by eBird's code whatever it is called, by eBird's name of this year or an earlier
    /// one, and by the Red List's.
    func testABirdIsFoundWhateverItIsCalled() throws {
        let birds = try table(); XCTAssertEqual(birds.version, "2026-1"); XCTAssertGreaterThan(birds.count, 11_000)
        for species in [IUCNSpecies("Schoeniclus schoeniclus"), IUCNSpecies("Emberiza schoeniclus"), IUCNSpecies("Schoeniclus schoeniclus", code: "reebun"), IUCNSpecies("Renamedus novus", code: "reebun")] {
            let status = try XCTUnwrap(own(birds.answer(species)), species.scientific)
            XCTAssertEqual(status.category, "LC"); XCTAssertEqual(status.listedName, "Emberiza schoeniclus"); XCTAssertFalse(status.isWithin)
            XCTAssertEqual(status.url?.absoluteString, "https://www.iucnredlist.org/species/22721012/155430396")
        }
        // Common birds AviList gave no category for.
        for (name, category) in [("Egretta garzetta", "LC"), ("Parus major", "LC"), ("Erithacus rubecula", "LC"), ("Astur gentilis", "LC"), ("Ardea ibis", "LC"), ("Aythya ferina", "VU"), ("Calidris alpina", "NT"), ("Saundersilarus saundersi", "VU"), ("Cinnyris ornatus", "LC")] {
            XCTAssertEqual(own(birds.answer(IUCNSpecies(name)))?.category, category, name)
        }
        XCTAssertNil(own(birds.answer(IUCNSpecies("Egretta garzetta")))?.listedName)
        // A code it does not know falls back on the name.
        XCTAssertEqual(own(birds.answer(IUCNSpecies("Parus major", code: "nosuch1")))?.category, "LC")
    }
    /// One the Red List counts under another says so; one it does not assess is told from one the table does not know.
    func testWhatTheRedListDoesNotAssessIsSaidPlainly() throws {
        let birds = try table()
        guard case .within(let magpie) = birds.answer(IUCNSpecies("Pica serica")) else { return XCTFail() }
        XCTAssertEqual(magpie.category, "LC"); XCTAssertEqual(magpie.listedName, "Pica pica"); XCTAssertTrue(magpie.isWithin)
        guard case .within(let gull) = birds.answer(IUCNSpecies("Larus vegae")) else { return XCTFail() }; XCTAssertEqual(gull.listedName, "Larus smithsonianus")
        for (name, other) in [("Ardea coromanda", "Bubulcus ibis"), ("Butorides atricapilla", "Butorides striata"), ("Porphyrio poliocephalus", "Porphyrio porphyrio"), ("Tyto javanica", "Tyto alba")] {
            guard case .within(let status) = birds.answer(IUCNSpecies(name)) else { XCTFail(name); continue }; XCTAssertEqual(status.listedName, other)
        }
        XCTAssertEqual(birds.answer(IUCNSpecies("Turdus nigrorum")), .notAssessed); XCTAssertEqual(birds.answer(IUCNSpecies("Turdus mindorensis")), .notAssessed)
        XCTAssertEqual(birds.answer(IUCNSpecies("Vulpes vulpes")), .unknown); XCTAssertEqual(birds.answer(IUCNSpecies("Ardea")), .unknown)
        // A bird the Red List has and eBird has put under another keeps its own status.
        XCTAssertEqual(own(birds.answer(IUCNSpecies("Molothrus armenti")))?.category, own(birds.answer(IUCNSpecies("Molothrus armenti", code: "brocow")))?.category)
        XCTAssertNotNil(own(birds.answer(IUCNSpecies("Molothrus armenti"))))
        XCTAssertEqual(RedListBirds.empty.answer(IUCNSpecies("Ardea alba")), .unknown)
    }
    /// Every row is whole: one of the known categories, a page to open, and each species once.
    func testEveryBirdInTheTableHasACategoryAndAPage() throws {
        struct Table: Decodable { let own, within, none, others: [[String]]; let also: [String: String] }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LinnetApp/Resources/red-list-birds.json")
        let rows = try JSONDecoder().decode(Table.self, from: Data(contentsOf: url)), known: Set = ["LC", "NT", "VU", "EN", "CR", "EW", "EX", "DD"], birds = try table()
        for row in rows.own + rows.within {
            XCTAssertTrue(known.contains(row[2]), row[1]); XCTAssertNotNil(row[3].range(of: #"^\d+/\d+$"#, options: .regularExpression), row[1])
        }
        for row in rows.others { XCTAssertTrue(known.contains(row[1]), row[0]); XCTAssertEqual(own(birds.answer(IUCNSpecies(row[0])))?.category, row[1], row[0]) }
        let codes = (rows.own + rows.within + rows.none).map { $0[0] }; XCTAssertEqual(Set(codes).count, codes.count); XCTAssertEqual(birds.count, codes.count)
        for (name, code) in rows.also { XCTAssertNotEqual(birds.answer(IUCNSpecies(name)), .unknown, name); XCTAssertTrue(codes.contains(code), name) }
        // The Red List has more than eleven thousand birds, and each is found under the Red List's own name.
        let listed = rows.own.map { $0.count > 4 ? $0[4] : $0[1] } + rows.others.map { $0[0] }; XCTAssertGreaterThan(listed.count, 11_100)
        for name in listed { XCTAssertNotNil(own(birds.answer(IUCNSpecies(name))), name) }
    }
}
