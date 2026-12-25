import NatureAtlasCore
import XCTest

final class TaxonMappingPageTests: XCTestCase {
    private func row(_ name: String?, _ id: String?, automatic: Bool, reason: String = "", candidates: [String] = []) -> NameCheckIndex.Row {
        NameCheckIndex.Row(scientificName: name, sourceID: id, automatic: automatic, reason: reason, candidates: candidates, existingTaxonID: nil)
    }
    private func name(_ scientific: String, id: String? = nil) -> TaxonMappingFields {
        var fields = TaxonMappingFields(source: .ebird, originalScientificName: scientific); fields.sourceTaxonID = id
        return fields
    }

    func testANameIsAutomaticOnlyWhenEveryObservationOfItIs() {
        let index = NameCheckIndex.build([
            row("Corvus macrorhynchos", "labcro1", automatic: true, candidates: ["Corvus macrorhynchos"]),
            row("Corvus macrorhynchos", "labcro1", automatic: true),
            row("Parus minor", "japtit2", automatic: true),
            row("Parus minor", "japtit2", automatic: false, reason: "local_taxon_conflict"),
            row("Motacilla alba lugens", nil, automatic: false, reason: "not_species_level"),
        ])
        XCTAssertEqual(NameCheckIndex.check(index, name("Corvus macrorhynchos", id: "labcro1")),
                       NameCheck(automatic: true, reason: nil, candidates: ["Corvus macrorhynchos"], existingTaxonID: nil))
        XCTAssertEqual(NameCheckIndex.check(index, name("Parus minor", id: "japtit2"))?.automatic, false)
        XCTAssertEqual(NameCheckIndex.check(index, name("Parus minor", id: "japtit2"))?.reason, "local_taxon_conflict")
        XCTAssertEqual(NameCheckIndex.check(index, name("motacilla alba LUGENS"))?.reason, "not_species_level", "found by name, case aside")
        XCTAssertNil(NameCheckIndex.check(index, name("Ardea alba")), "a name the table never saw has no verdict")
        let tally = NameCheckIndex.tally([name("Corvus macrorhynchos", id: "labcro1"), name("Parus minor", id: "japtit2"),
                                          name("Motacilla alba lugens"), name("Ardea alba")], index)
        XCTAssertEqual(tally.automatic, 1); XCTAssertEqual(tally.review, 3, "a name the table never saw is left to a person too")
    }

    func testTheSourceIDIsTriedBeforeTheName() {
        let index = NameCheckIndex.build([row("Old name", "abc1", automatic: false, reason: "renamed_since_release")])
        XCTAssertEqual(NameCheckIndex.check(index, name("New name", id: "ABC1"))?.reason, "renamed_since_release")
        XCTAssertEqual(NameCheckIndex.title("renamed_since_release"), "eBird 已更改此学名")
        XCTAssertEqual(NameCheckIndex.title("something new"), "需人工确认")
    }

    func testANewTaxonStartsFromTheShapeOfItsName() {
        XCTAssertEqual(TaxonRank.guess("Parus minor"), .species)
        XCTAssertEqual(TaxonRank.guess("Motacilla alba lugens"), .subspecies)
        XCTAssertEqual(TaxonRank.guess("Corvus sp."), .species, "two words, still a person's call to change")
        XCTAssertEqual(TaxonRank.guess("Aves"), .unknown)
        XCTAssertEqual(TaxonRank.subspecies.chineseTitle, "亚种")
    }

    func testAConfirmedNameSaysItsSpeciesOnlyWhenItReadsDifferently() {
        var source = TaxonMappingFields(source: .ebird, originalScientificName: "Columba livia"); source.originalCommonName = "原鸽"
        var taxon = TaxonFields(scientificName: "Columba livia"); taxon.chineseName = "原鸽"
        XCTAssertFalse(TaxonMappingRow.differs(taxon, from: source), "the same name twice is not said")
        source.originalCommonName = "原鸽 (野化家鸽)"
        XCTAssertFalse(TaxonMappingRow.differs(taxon, from: source), "a form in brackets is still the same species name")
        source.originalCommonName = "カワラバト"; taxon.japaneseName = "カワラバト"; taxon.englishName = "Rock Pigeon"
        XCTAssertFalse(TaxonMappingRow.differs(taxon, from: source), "a file in another language names the same species")
        var renamed = TaxonMappingFields(source: .ebird, originalScientificName: "Larus ridibundus"); renamed.originalCommonName = "红嘴鸥"
        var current = TaxonFields(scientificName: "Chroicocephalus ridibundus"); current.chineseName = "红嘴鸥"
        XCTAssertTrue(TaxonMappingRow.differs(current, from: renamed), "a species under another scientific name is said")
    }
}
