import Foundation
import XCTest
@testable import NatureAtlasCore

final class TaxonomyMatchingTests: XCTestCase, @unchecked Sendable {
    static let header = "TAXON_ORDER,CATEGORY,SPECIES_CODE,TAXON_CONCEPT_ID,PRIMARY_COM_NAME,SCI_NAME,ORDER,FAMILY,SPECIES_GROUP,REPORT_AS\n"
    static let species = "1,species,comkin1,avibase-test-one,Common Kingfisher,Alcedo atthis,Coraciiformes,Alcedinidae,Kingfishers,\n"
    static func reference(extra: String = "", version: String = "2025", concept: String = "avibase-test-one", name: String = "Alcedo atthis") throws -> EBirdTaxonomyReference {
        let data = Data((header + species.replacingOccurrences(of: "avibase-test-one", with: concept).replacingOccurrences(of: "Alcedo atthis", with: name) + extra).utf8)
        return try EBirdTaxonomyReference(csv: data, manifest: TaxonomyReferenceManifest(version: version, sha256: ImportCanonical.hash(data),
            sourceURL: URL(string: "https://example.invalid/TEST-taxonomy.csv")!, citation: "Explicit synthetic test fixture"))
    }
    static func observation(name: String = "Alcedo atthis", code: String? = nil, version: String = "", order: String? = "1") throws -> Observation {
        var f = ObservationFields(observedOn: "2026-01-01"); f.source = .ebird
        f.originalScientificName = name; f.originalTaxonID = code
        var raw = ["Taxonomy Version": version]; raw["Taxonomic Order"] = order
        f.rawPayload = try ImportCanonical.json(raw)
        let stamp = Date(timeIntervalSince1970: 1)
        return Observation(id: UUID(), fields: f, metadata: RecordMetadata(createdAt: stamp, updatedAt: stamp, revision: 1, originDeviceID: UUID(), deletedAt: nil))
    }

    func testReferenceChecksumColumnsAndDuplicateIDsAreValidated() throws {
        let reference = try Self.reference(); XCTAssertEqual(reference.taxa.count, 1)
        XCTAssertThrowsError(try EBirdTaxonomyReference(csv: Data("invalid".utf8), manifest: reference.manifest))
        XCTAssertThrowsError(try Self.reference(extra: Self.species))
        XCTAssertThrowsError(try Self.reference(extra: "NaN,species,bad,avibase-bad,Bad,Bad species,Order,Family,,\n"))
    }

    func testExactSourceIDVersionAndNameMatchWithoutInventingMetadata() throws {
        let reference = try Self.reference()
        let observation = try Self.observation(code: "comkin1", version: "2025", order: nil)
        let match = reference.match(observation)
        XCTAssertEqual(match.decision, .automatic); XCTAssertEqual(match.reason, "exact_id_version_name")
        XCTAssertEqual(match.originalTaxonID, "comkin1"); XCTAssertEqual(match.sourceTaxonomyVersion, "2025")
        let legacy = reference.match(try Self.observation())
        XCTAssertEqual(legacy.decision, .automatic); XCTAssertEqual(legacy.reason, "exact_name_and_order")
        XCTAssertNil(legacy.originalTaxonID); XCTAssertEqual(legacy.sourceTaxonomyVersion, "")
    }

    func testUnknownVersionsNamesIDsAndMissingCorroborationNeverGuess() throws {
        let reference = try Self.reference()
        let cases: [(Observation, TaxonomyMatchDecision, String)] = [
            (try Self.observation(version: "2024"), .reviewRequired, "source_version_conflict"),
            (try Self.observation(order: nil), .reviewRequired, "missing_corroboration"),
            (try Self.observation(order: "999"), .reviewRequired, "taxonomic_order_conflict"),
            (try Self.observation(code: "unknown"), .unmatched, "source_id_not_found"),
            (try Self.observation(name: "Unknown species"), .unmatched, "name_not_found"),
            (try Self.observation(name: "Egretta garzetta", code: "comkin1", version: "2025"), .reviewRequired, "source_id_name_conflict")
        ]
        for (input, decision, reason) in cases {
            let result = reference.match(input); XCTAssertEqual(result.decision, decision); XCTAssertEqual(result.reason, reason)
        }
    }

    func testNonSpeciesAndAmbiguousNamesRemainForReview() throws {
        let reference = try Self.reference(extra: "2,spuh,unid,avibase-test-two,Kingfisher sp.,Alcedo sp.,Coraciiformes,Alcedinidae,Kingfishers,comkin1\n")
        let broad = reference.match(try Self.observation(name: "Alcedo sp.", order: "2"))
        XCTAssertEqual(broad.decision, .reviewRequired); XCTAssertEqual(broad.reason, "not_species_level")
        let ambiguous = try Self.reference(extra: "2,species,other,avibase-test-other,Other,Alcedo atthis,Coraciiformes,Alcedinidae,Kingfishers,\n")
        XCTAssertEqual(ambiguous.match(try Self.observation()).decision, .ambiguous)
    }

    func testApplicationReimportReopenAndRepeatedApplyAreIdempotent() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var rows = [CSVFixture.row(name: "Alcedo atthis"), CSVFixture.row(name: "Alcedo atthis", id: "S_TEST_2")]
        for i in rows.indices { rows[i]["Taxonomic Order"] = "1" }
        let file = try ObservationCSVImporter.parse(CSVFixture.data(rows))
        _ = try await f.store.importObservations(f.plan(file))
        let before = try await f.store.observations()
        let plan = try await f.store.previewEBirdTaxonomy(Self.reference())
        XCTAssertEqual(plan.automaticCount, 2); XCTAssertEqual(plan.distinctAutomaticTaxa, 1)
        let receipt = try await f.store.applyEBirdTaxonomy(planID: plan.id)
        XCTAssertEqual(receipt.createdTaxa, 1); XCTAssertEqual(receipt.applied.count, 2)
        let after = try await f.store.observations()
        for original in before {
            let saved = try XCTUnwrap(after.first { $0.id == original.id })
            XCTAssertEqual(saved.fields.rawPayload, original.fields.rawPayload)
            XCTAssertEqual(saved.fields.sourceItemKey, original.fields.sourceItemKey)
            XCTAssertNil(saved.fields.originalTaxonID); XCTAssertEqual(saved.fields.identificationStatus, .confirmed)
        }
        let repeated = try await f.store.applyEBirdTaxonomy(planID: plan.id)
        XCTAssertTrue(repeated.wasAlreadyApplied)
        assertCSVEqual(try await f.store.observations(), after)
        assertCSVEqual(try await f.store.previewEBirdTaxonomy(Self.reference()).automaticCount, 0)
        let reimport = try await f.plan(file); XCTAssertEqual(reimport.duplicateCount, 2)
        _ = try await f.store.importObservations(reimport)
        assertCSVEqual(try await f.store.taxa().count, 1)
        for i in rows.indices { rows[i]["Species Code"] = "comkin1"; rows[i]["Taxonomy Version"] = "2025" }
        let enrichedFile = try ObservationCSVImporter.parse(CSVFixture.encode(rows, headers: CSVFixture.headers + ["Species Code", "Taxonomy Version"]))
        let enriched = try await f.plan(enrichedFile)
        XCTAssertEqual(enriched.newCount, 0); XCTAssertEqual(enriched.rows.filter { $0.disposition == .conflict }.count, 2)
        let enrichedResult = try await f.store.importObservations(enriched)
        XCTAssertEqual(enrichedResult.inserted, 0)
        assertCSVEqual(try await f.store.observations(), after)
        var changedOrder = CSVFixture.row(name: "Alcedo atthis", id: "S_FUTURE")
        changedOrder["Taxonomic Order"] = "999"
        let changed = try await f.plan(ObservationCSVImporter.parse(CSVFixture.data([changedOrder])))
        XCTAssertNil(changed.rows.first?.taxonID, "An unknown-version auto mapping must recheck its supporting taxonomy fields.")
        try await f.store.close()
        let reopened = try LibraryStore(root: f.root, mode: .existing)
        assertCSVEqual(try await reopened.applyEBirdTaxonomy(planID: plan.id).wasAlreadyApplied, true)
        assertCSVEqual(try await reopened.snapshot().schemaVersion, SchemaMigrator.currentVersion)
        try await reopened.close()
    }

    func testStalePreviewAndAuditFailureRollBackAllChanges() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.row(name: "Alcedo atthis"); row["Taxonomic Order"] = "1"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row]))))
        let stale = try await f.store.previewEBirdTaxonomy(Self.reference())
        _ = try await f.store.createTaxon(TaxonFields(scientificName: "TEST unrelated"))
        do { _ = try await f.store.applyEBirdTaxonomy(planID: stale.id); XCTFail("Expected stale preview rejection") } catch { }
        let plan = try await f.store.previewEBirdTaxonomy(Self.reference())
        let db = try SQLiteConnection(url: f.root.appendingPathComponent("atlas.sqlite"))
        try db.executeScript("CREATE TRIGGER test_audit_failure BEFORE INSERT ON library_metadata WHEN NEW.key LIKE 'taxonomy.match.%' BEGIN SELECT RAISE(ABORT,'TEST audit failure'); END;")
        do { _ = try await f.store.applyEBirdTaxonomy(planID: plan.id); XCTFail("Expected atomic rollback") } catch { }
        assertCSVEqual(try await f.store.taxa().count, 1)
        assertCSVEqual(try await f.store.observations().first?.fields.identificationStatus, .unidentified)
        assertCSVEqual(try await f.store.taxonMappings().filter { $0.fields.status == .confirmed }.count, 0)
        try db.close(); try await f.store.close()
    }

    func testRejectedMappingIsNeverOverridden() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.row(name: "Alcedo atthis"); row["Taxonomic Order"] = "1"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row]))))
        var mapping = TaxonMappingFields(source: .ebird, originalScientificName: "Alcedo atthis")
        mapping.sourceTaxonID = "comkin1"; mapping.taxonomyVersion = "2025"; mapping.status = .rejected
        _ = try await f.store.createTaxonMapping(mapping)
        let rejected = try await f.store.previewEBirdTaxonomy(Self.reference())
        XCTAssertEqual(rejected.reviewCount, 1); XCTAssertEqual(rejected.rows.first?.reason, "human_rejected_mapping")
        try await f.store.close()
    }

    func testExistingAcceptedTaxonIsReusedButDuplicateLocalNamesAreAmbiguous() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.row(name: "Alcedo atthis"); row["Taxonomic Order"] = "1"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row]))))
        var fields = TaxonFields(scientificName: "Alcedo atthis"); fields.status = .accepted; fields.lineage.className = "Aves"
        let existing = try await f.store.createTaxon(fields)
        let reusable = try await f.store.previewEBirdTaxonomy(Self.reference())
        XCTAssertEqual(reusable.rows.first?.existingTaxonID, existing.id)
        fields.scientificName = "Alcedo  atthis"
        _ = try await f.store.createTaxon(fields)
        let ambiguous = try await f.store.previewEBirdTaxonomy(Self.reference())
        XCTAssertEqual(ambiguous.ambiguousCount, 1); XCTAssertEqual(ambiguous.automaticCount, 0)
        try await f.store.close()
    }

    func testExistingImporterRejectsConflictingNamesForKnownSourceID() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var taxon = TaxonFields(scientificName: "Alcedo atthis"); taxon.status = .accepted
        let saved = try await f.store.createTaxon(taxon)
        var mapping = TaxonMappingFields(source: .ebird, originalScientificName: "Alcedo atthis")
        mapping.sourceTaxonID = "comkin1"; mapping.taxonomyVersion = "2025"; mapping.status = .confirmed; mapping.taxonID = saved.id
        _ = try await f.store.createTaxonMapping(mapping)
        var row = CSVFixture.row(name: "Egretta garzetta"); row["Species Code"] = "comkin1"; row["Taxonomy Version"] = "2025"
        let file = try ObservationCSVImporter.parse(CSVFixture.encode([row], headers: CSVFixture.headers + ["Species Code", "Taxonomy Version"]))
        let plan = try await f.plan(file)
        XCTAssertNil(plan.rows.first?.taxonID)
        let imported = try await f.store.importObservations(plan)
        XCTAssertEqual(imported.inserted, 1)
        assertCSVEqual(try await f.store.observations().first?.fields.identificationStatus, .unidentified)
        assertCSVEqual(try await f.store.taxonMappings().count, 1)
        let review = try await f.store.previewEBirdTaxonomy(Self.reference())
        XCTAssertEqual(review.reviewCount, 1); XCTAssertEqual(review.rows.first?.reason, "source_id_name_conflict")
        try await f.store.close()
    }

    func testExistingCandidateAssignmentIsPreservedForReview() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        var row = CSVFixture.row(name: "Alcedo atthis"); row["Taxonomic Order"] = "1"
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row]))))
        let candidate = try await f.store.createTaxon(TaxonFields(scientificName: "TEST candidate"))
        let observation = try await f.store.observations()[0]
        let db = try SQLiteConnection(url: f.root.appendingPathComponent("atlas.sqlite"))
        try db.execute("UPDATE observations SET taxon_id=?,identification_status='candidate' WHERE id=?", [.text(candidate.id.uuidString), .text(observation.id.uuidString)])
        try db.close()
        let before = try await f.store.observations()
        let plan = try await f.store.previewEBirdTaxonomy(Self.reference())
        XCTAssertEqual(plan.reviewCount, 1); XCTAssertEqual(plan.rows.first?.reason, "existing_observation_taxon_conflict")
        let applied = try await f.store.applyEBirdTaxonomy(planID: plan.id)
        XCTAssertTrue(applied.applied.isEmpty); XCTAssertEqual(applied.createdTaxa, 0)
        assertCSVEqual(try await f.store.observations(), before)
        try await f.store.close()
    }

    private static let header2026 = "taxon_order,category,species_code,bio_concept_code,primary_com_name,sci_name,order1,family,species_group,sparse_report_as,report_as,four_letter_code,extinct,extinct_year\r\n"
    /// Same kingfisher concept with a new order, a thrush whose name now stands for a narrower species, and a renamed heron.
    private static func release(_ version: String, _ rows: String, new: Bool) throws -> EBirdTaxonomyReference {
        let data = Data(((new ? header2026 : header) + rows).utf8)
        return try EBirdTaxonomyReference(csv: data, manifest: TaxonomyReferenceManifest(version: version, sha256: ImportCanonical.hash(data),
            sourceURL: URL(string: "https://example.invalid/TEST-taxonomy.csv")!, citation: "Explicit synthetic test fixture"))
    }
    private static func releases() throws -> (old: EBirdTaxonomyReference, new: EBirdTaxonomyReference) {
        (try release("2025", species + "20,species,blwthr1,avibase-wide,Blue Whistling-Thrush,Myophonus caeruleus,Passeriformes,Muscicapidae,,\n"
            + "21,issf,bluwht1,avibase-narrow,Blue (Black-billed),Myophonus caeruleus caeruleus,Passeriformes,Muscicapidae,,blwthr1\n"
            + "30,species,rocpig,avibase-pigeon,Rock Pigeon,Columba livia,Columbiformes,Columbidae,,\n31,domestic,rocpig1,avibase-feral,Feral Pigeon,Columba livia (Feral Pigeon),Columbiformes,Columbidae,,rocpig\n"
            + "32,domestic,mallar2,avibase-dom,Domestic Mallard,Anas platyrhynchos (Domestic type),Anseriformes,Anatidae,,rocpig\n"
            + "40,species,categr,avibase-egret,Cattle Egret,Bubulcus ibis,Pelecaniformes,Ardeidae,,\n", new: false),
         try release("2026", "5,species,comkin1,avibase-test-one,Common Kingfisher,Alcedo atthis,Coraciiformes,Alcedinidae,,,comkin1,,0,\r\n"
            + "25,species,bluwht1,avibase-narrow,Chinese Whistling-Thrush,Myophonus caeruleus,Passeriformes,Muscicapidae,,,bluwht1,,0,\r\n"
            + "26,slash,blwthr1,avibase-wide,Chinese/Yellow-billed,Myophonus caeruleus/flavirostris,Passeriformes,Muscicapidae,,,blwthr1,,0,\r\n"
            + "35,species,rocpig,avibase-pigeon,Rock Pigeon,Columba livia,Columbiformes,Columbidae,,,rocpig,,0,\r\n36,domestic,rocpig1,avibase-feral,Feral Pigeon,Columba livia (Feral Pigeon),Columbiformes,Columbidae,,rocpig,rocpig,,0,\r\n"
            + "45,species,categr,avibase-egret,Western Cattle-Egret,Ardea ibis,Pelecaniformes,Ardeidae,,,categr,,0,\r\n", new: true))
    }

    func testReleaseOfARowIsRecognizedAndOnlyUnchangedConceptsCarryOver() throws {
        let (old, new) = try Self.releases()
        XCTAssertEqual(new.taxa.count, 6); XCTAssertEqual(new.byCode["comkin1"]?.reportAs, "")
        func reason(_ reference: EBirdTaxonomyReference, _ others: [EBirdTaxonomyReference], _ name: String, _ order: String) throws -> String {
            let result = reference.match(try Self.observation(name: name, order: order), others: others)
            return (result.decision == .automatic ? "auto:" + result.candidates[0].code + ":" : "") + result.reason
        }
        XCTAssertEqual(try reason(old, [], "Alcedo atthis", "5"), "release_not_installed")
        XCTAssertEqual(try reason(new, [old], "Alcedo atthis", "5"), "auto:comkin1:exact_name_and_order")
        XCTAssertEqual(try reason(new, [old], "Alcedo atthis", "1"), "auto:comkin1:same_concept_in_other_release")
        XCTAssertEqual(try reason(new, [old], "Alcedo atthis", "777"), "release_not_installed")
        // The split keeps the name, so the name alone would have merged two different species.
        XCTAssertEqual(try reason(new, [old], "Myophonus caeruleus", "20"), "concept_changed_since_release")
        XCTAssertEqual(try reason(new, [old], "Myophonus caeruleus", "25"), "auto:bluwht1:exact_name_and_order")
        XCTAssertEqual(try reason(new, [old], "Bubulcus ibis", "40"), "renamed_since_release")
        XCTAssertEqual(try reason(new, [], "Bubulcus ibis", "40"), "name_not_found")
    }

    func testFeralPigeonAndSubspeciesGroupsCountAsTheirSpeciesButOtherDomesticTypesDoNot() throws {
        let (old, new) = try Self.releases()
        for (reference, order) in [(old, "31"), (new, "36")] {
            let result = reference.match(try Self.observation(name: "Columba livia (Feral Pigeon)", order: order))
            XCTAssertEqual(result.decision, .automatic); XCTAssertEqual(result.candidates[0].code, "rocpig"); XCTAssertEqual(result.reason, "reported_as_species")
            XCTAssertEqual(reference.match(try Self.observation(name: "Columba livia (Feral Pigeon)", order: "999")).reason, "taxonomic_order_conflict")
        }
        XCTAssertEqual(old.match(try Self.observation(name: "Myophonus caeruleus caeruleus", order: "21")).candidates[0].code, "blwthr1")
        XCTAssertEqual(old.match(try Self.observation(name: "Anas platyrhynchos (Domestic type)", order: "32")).reason, "not_species_level")
    }

    /// After an import nobody is asked about a name eBird's own rules settle: forms count as their species, and a name eBird
    /// counts as no species is listed, kept out of what waits, and out of an outing's number of species.
    func testNamesEBirdSettlesAreNotLeftToThePerson() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let person = try await f.store.snapshot().people[0].id
        let list = "5,species,comkin1,k,Common Kingfisher,Alcedo atthis,Coraciiformes,Alcedinidae,,,comkin1,,0,\r\n6,intergrade,comkin2,k2,Common Kingfisher (A x B),Alcedo atthis a x b,Coraciiformes,Alcedinidae,,comkin1,comkin1,,0,\r\n"
            + "7,form,comkin3,k3,Common Kingfisher (Pale),Alcedo atthis (Pale),Coraciiformes,Alcedinidae,,comkin1,comkin1,,0,\r\n8,form,newkin,k4,Kingfisher (undescribed form),Alcedo [undescribed form],Coraciiformes,Alcedinidae,,,newkin,,0,\r\n"
            + "9,spuh,kingsp,k5,kingfisher sp.,Alcedo sp.,Coraciiformes,Alcedinidae,,,kingsp,,0,\r\n10,slash,kingsl,k6,A/B,Alcedo atthis/other,Coraciiformes,Alcedinidae,,,kingsl,,0,\r\n11,hybrid,kinghy,k7,A x B (hybrid),Alcedo atthis x other,Coraciiformes,Alcedinidae,,,kinghy,,0,\r\n"
            + "12,domestic,kingdo,k8,Kingfisher (Domestic type),Alcedo atthis (Domestic type),Coraciiformes,Alcedinidae,,comkin1,comkin1,,0,\r\n"
        func row(_ name: String, _ order: String) -> [String: String] { var r = CSVFixture.row(name: name, id: "S1"); r["Taxonomic Order"] = order; return r }
        let names = [("Alcedo atthis a x b", "6"), ("Alcedo atthis (Pale)", "7"), ("Alcedo [undescribed form]", "8"), ("Alcedo sp.", "9"), ("Alcedo atthis/other", "10"), ("Alcedo atthis x other", "11"), ("Alcedo atthis (Domestic type)", "12"), ("Avis ignota", "99")]
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data(names.map { row($0.0, $0.1) }))))
        var filter = InboxFilter(); filter.personID = person
        func waiting() async throws -> [String] { try await f.store.inbox(.pendingMappings, filter: filter).entries.map(\.title).sorted() }
        assertCSVEqual(try await waiting().count, 8); assertCSVEqual(try await f.store.countFormsAsSpecies(), 0)

        _ = try await f.store.installEBirdReference(csv: Data((Self.header2026 + list).utf8), filename: "eBird_Taxonomy_v2026-october-2026.csv")
        assertCSVEqual(try await f.store.countFormsAsSpecies(), 2); assertCSVEqual(try await f.store.countFormsAsSpecies(), 0)
        // A name the list does not know is still for the person.
        assertCSVEqual(try await waiting(), ["Avis ignota"])
        assertCSVEqual(try await f.store.inboxCounts(filter).first { $0.category == .pendingMappings }?.count, 1)
        let settled = try await f.store.namesSettledByEBird(personID: person)
        XCTAssertEqual(settled.counted.map(\.scientificName), ["Alcedo atthis (Pale)", "Alcedo atthis a x b"]); XCTAssertEqual(Set(settled.counted.map(\.species.scientificName)), ["Alcedo atthis"])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: settled.uncounted.map { ($0.scientificName, $0.kind) }), ["Alcedo sp.": .spuh, "Alcedo atthis/other": .slash, "Alcedo atthis x other": .hybrid, "Alcedo atthis (Domestic type)": .domestic, "Alcedo [undescribed form]": .form])
        let outing = try await f.store.outings(personID: person)[0]
        XCTAssertEqual(outing.species.count, 7, "both forms are one kingfisher; the others stay listed"); XCTAssertEqual(outing.speciesCount, 2, "the kingfisher and the unknown name")
        try await f.store.close()
    }

    func testANameNoListKnowsSaysByItselfThatItIsNoSpecies() {
        func written(_ name: String) -> EBirdUncountedName? { EBirdTaxonomyReference.written(name) }
        XCTAssertEqual(written("Anas sp."), .spuh); XCTAssertEqual(written("Anatidae sp."), .spuh); XCTAssertEqual(written("Corvus corone/macrorhynchos"), .slash); XCTAssertEqual(written("Avis alba/Turdus merula"), .slash)
        XCTAssertEqual(written("Anas acuta x crecca"), .hybrid); XCTAssertEqual(written("Anas acuta x Mareca penelope"), .hybrid)
        for name in ["Anas acuta", "Larus fuscus heuglini/barabensis", "Junco hyemalis hyemalis x oreganus", "Columba livia (Feral Pigeon)", "Anas"] { XCTAssertNil(written(name), name) }
    }

    func testYearlyReleaseKeepsOldRecordsConfirmedAndAddsNewOnesToTheSameSpecies() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let (old, new) = try Self.releases()
        func row(_ name: String, _ order: String, _ id: String) -> [String: String] { var r = CSVFixture.row(name: name, id: id); r["Taxonomic Order"] = order; return r }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row("Alcedo atthis", "1", "S1"), row("Columba livia (Feral Pigeon)", "31", "S2")]))))
        let first = try await f.store.previewEBirdTaxonomy(old); XCTAssertEqual(first.automaticCount, 2)
        _ = try await f.store.applyEBirdTaxonomy(planID: first.id)
        // The next export renumbers old rows and adds new checklists.
        let file = try ObservationCSVImporter.parse(CSVFixture.data([row("Alcedo atthis", "5", "S1"), row("Columba livia (Feral Pigeon)", "36", "S2"),
            row("Alcedo atthis", "5", "S3"), row("Columba livia (Feral Pigeon)", "36", "S4"), row("Myophonus caeruleus", "25", "S5")]))
        let plan = try await f.plan(file, policy: .reconcileChecklists)
        XCTAssertEqual(plan.duplicateCount, 2); XCTAssertEqual(plan.changedCount, 0); XCTAssertEqual(plan.newCount, 3)
        _ = try await f.store.importObservations(plan)
        let outdated = try await f.store.previewEBirdTaxonomy(old)
        XCTAssertEqual(outdated.automaticCount, 0); XCTAssertEqual(Set(outdated.rows.map(\.reason)), ["release_not_installed"])
        let second = try await f.store.previewEBirdTaxonomy(new, others: [old]); XCTAssertEqual(second.automaticCount, 3)
        let receipt = try await f.store.applyEBirdTaxonomy(planID: second.id); XCTAssertEqual(receipt.createdTaxa, 1)
        let observations = try await f.store.observations(), taxa = try await f.store.taxa()
        XCTAssertEqual(taxa.count, 3); XCTAssertTrue(observations.allSatisfy { $0.fields.identificationStatus == .confirmed })
        XCTAssertEqual(Set(observations.filter { $0.fields.originalScientificName == "Alcedo atthis" }.compactMap(\.fields.taxonID)).count, 1)
        XCTAssertTrue(observations.filter { $0.fields.originalScientificName?.contains("Feral") == true }.allSatisfy { o in taxa.first { $0.id == o.fields.taxonID }?.fields.scientificName == "Columba livia" })
        // Both generations still pass the LifeDex source check, and the next import recognizes both.
        let person = try await f.store.snapshot().people[0].id
        let reviews = try await f.store.personalLifeDexReviews(personIDs: [person])
        XCTAssertFalse(reviews.contains { $0.reason == "source_identity_conflict" })
        let again = try await f.plan(ObservationCSVImporter.parse(CSVFixture.data([row("Alcedo atthis", "5", "S9")])))
        XCTAssertNotNil(again.rows[0].taxonID)
        try await f.store.close()
    }

    func testInstallingAReleaseExtendsOnlyUnchangedConfirmedNames() async throws {
        let f = try await CSVImportFixture(); defer { f.temp.remove() }
        let (old, new) = try Self.releases()
        func csv(_ reference: EBirdTaxonomyReference, _ header: String, new: Bool) -> Data {
            Data((header + reference.taxa.map { [$0.taxonomicOrder, $0.category, $0.code, $0.conceptID, $0.englishName, $0.scientificName, $0.order, $0.family, "", $0.reportAs]
                .joined(separator: ",") + (new ? ",\($0.code),,0,\r\n" : "\n") }.joined()).utf8)
        }
        func row(_ name: String, _ order: String, _ id: String) -> [String: String] { var r = CSVFixture.row(name: name, id: id); r["Taxonomic Order"] = order; return r }
        _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row("Alcedo atthis", "1", "S1"), row("Myophonus caeruleus", "20", "S2")]))))
        _ = try await f.store.installEBirdReference(csv: csv(old, Self.header, new: false), filename: "eBird_taxonomy_v2025.csv")
        _ = try await f.store.applyEBirdTaxonomy(planID: f.store.previewInstalledEBirdMatch().id)
        let before = try await f.store.observations()
        let next = try ObservationCSVImporter.parse(CSVFixture.data([row("Alcedo atthis", "5", "S3"), row("Myophonus caeruleus", "25", "S4")]))
        assertCSVEqual(try await f.plan(next).rows.map(\.taxonID), [nil, nil])
        _ = try await f.store.installEBirdReference(csv: csv(new, Self.header2026, new: true), filename: "eBird_Taxonomy_v2026-october-2026.csv")
        assertCSVEqual(try await f.store.observations(), before)
        let plan = try await f.plan(next)
        let kingfisher = before.first { $0.fields.originalScientificName == "Alcedo atthis" }!.fields.taxonID
        XCTAssertEqual(plan.rows.map(\.taxonID), [kingfisher, nil])
        _ = try await f.store.importObservations(plan)
        let match = try await f.store.previewInstalledEBirdMatch()
        XCTAssertEqual(match.automaticCount, 0); XCTAssertEqual(match.rows.map(\.reason), ["local_concept_conflict"])
        try await f.store.close()
    }

    func testNewReleaseCannotSilentlyMergeChangedConceptOrDuplicateRenamedConcept() async throws {
        for renamed in [false, true] {
            let f = try await CSVImportFixture(); defer { f.temp.remove() }
            var row = CSVFixture.row(name: "Alcedo atthis"); row["Taxonomic Order"] = "1"
            _ = try await f.store.importObservations(f.plan(ObservationCSVImporter.parse(CSVFixture.data([row]))))
            let original = try await f.store.previewEBirdTaxonomy(Self.reference())
            _ = try await f.store.applyEBirdTaxonomy(planID: original.id)
            let name = renamed ? "Alcedo updated" : "Alcedo atthis"
            var newer = CSVFixture.row(name: name, id: "S_NEW_VERSION"); newer["Taxonomic Order"] = "1"; newer["Taxonomy Version"] = "2026"
            let file = try ObservationCSVImporter.parse(CSVFixture.encode([newer], headers: CSVFixture.headers + ["Taxonomy Version"]))
            _ = try await f.store.importObservations(f.plan(file))
            let reference = try Self.reference(version: "2026", concept: renamed ? "avibase-test-one" : "avibase-changed", name: name)
            let plan = try await f.store.previewEBirdTaxonomy(reference)
            XCTAssertEqual(plan.reviewCount, 1); XCTAssertEqual(plan.automaticCount, 0)
            XCTAssertEqual(plan.rows.first?.reason, renamed ? "local_concept_name_change" : "local_concept_conflict")
            let applied = try await f.store.applyEBirdTaxonomy(planID: plan.id)
            XCTAssertEqual(applied.createdTaxa, 0); XCTAssertTrue(applied.applied.isEmpty)
            assertCSVEqual(try await f.store.taxa().count, 1)
            try await f.store.close()
        }
    }
}
