import Foundation
import XCTest
@testable import LinnetCore

final class OriginalDecisionTests: XCTestCase, @unchecked Sendable {
    private let header = "taxon_order,category,species_code,bio_concept_code,primary_com_name,sci_name,order1,family,species_group,sparse_report_as,report_as,four_letter_code,extinct,extinct_year\r\n"
    private func reference() -> Data {
        Data((header + "5,species,comkin1,avibase-a,Common Kingfisher,Alcedo atthis,Coraciiformes,Alcedinidae (Kingfishers),,,comkin1,,0,\r\n"
            + "9,species,gadwal,avibase-b,Gadwall,Mareca strepera,Anseriformes,Anatidae (Ducks),,,gadwal,,0,\r\n"
            + "26,slash,blwthr1,avibase-c,Chinese/Yellow-billed,Myophonus caeruleus/flavirostris,Passeriformes,Muscicapidae,,,blwthr1,,0,\r\n").utf8)
    }
    private func label(_ code: String, _ name: String, index: Int = 0) -> BirdSpeciesLabel { BirdSpeciesLabel(index: index, ebirdCode: code, scientificName: name, englishName: code, category: "species") }
    private func original(_ stem: String, _ time: String = "2026-11-19T13:00:00", sub: String? = "78", folder: String = "A") -> OriginalPhoto {
        OriginalPhoto(path: folder + "/" + stem + ".NEF", fileSize: 10, modified: 1, capturedAt: time, subsecond: sub, camera: "Z f")
    }
    private func withStore(_ body: (TemporaryDirectory, LibraryStore, Person, Person) async throws -> Void) async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library"))
        _ = try await store.installEBirdReference(csv: reference(), filename: "eBird_Taxonomy_v2026.csv")
        let people = try await store.snapshot().people
        try await body(temp, store, people[0], people[1])
        try await store.close()
    }
    private func importJPEG(_ store: LibraryStore, _ temp: TemporaryDirectory, name: String, person: Person, date: String = "2026:11:19 13:00:00", color: UInt8 = 20, sub: String? = "123") async throws -> UUID {
        let url = temp.url.appendingPathComponent("Out/" + name + ".jpg"); try JPEGFixture.write(url, color: color, make: "NIKON CORPORATION", model: "NIKON Z 8", date: date, subsecond: sub)
        var draft = JPEGImportDraft(source: try JPEGInspector.inspect(url)); draft.photographerID = person.id
        let before = try await Set(store.readyPhotos().map(\.id)); let result = try await store.importJPEGs([draft]); XCTAssertEqual(result.imported, 1)
        return try await store.readyPhotos().first { !before.contains($0.id) }!.id
    }
    private func species(_ store: LibraryStore, _ photo: UUID) async throws -> [String] { try await store.photoDetail(id: photo).taxa.map { $0.taxon.fields.scientificName + ":" + $0.link.fields.status.rawValue } }

    func testDecisionSurvivesMovedFoldersIsPerPersonAndChangesNothingElse() async throws {
        try await withStore { _, store, a, b in
            let shots = [original("DSC_1"), original("DSC_2", sub: "10")]
            let receipt = try await store.decideOriginals(shots, personID: a.id, choice: .label(label("gadwal", "Mareca strepera")), suggestions: ["A/DSC_1.NEF": .init(code: "gadwal", score: 0.9)], model: "m")
            XCTAssertEqual(receipt.count, 2); XCTAssertEqual(receipt.worksUpdated, 0)
            let decisions = try await store.originalDecisions(personID: a.id)
            XCTAssertEqual(decisions[OriginalIdentity(original("dsc_1", sub: "780", folder: "Moved/else"))!]?.first?.taxon?.scientificName, "Mareca strepera")
            XCTAssertEqual(decisions[OriginalIdentity(shots[1])!]?.first?.ebirdCode, "gadwal")
            XCTAssertNil(decisions[OriginalIdentity(original("DSC_1", sub: "79"))!], "another shot in the same second is another original")
            XCTAssertNil(decisions[OriginalIdentity(original("DSC_1", "2026-11-19T13:00:01"))!])
            let other = try await store.originalDecisions(personID: b.id); XCTAssertTrue(other.isEmpty)
            let sameDay = try await store.originalDecisions(personID: a.id, date: "2026-11-19"), otherDay = try await store.originalDecisions(personID: a.id, date: "2026-11-20")
            XCTAssertEqual(sameDay.count, 2); XCTAssertTrue(otherDay.isEmpty)
            let taxa = try await store.taxa(); XCTAssertEqual(taxa.count, 1); XCTAssertEqual(taxa[0].fields.status, .accepted); XCTAssertEqual(taxa[0].fields.lineage.family, "Anatidae")
            _ = try await store.decideOriginals([original("DSC_3")], personID: b.id, choice: .label(label("gadwal", "Mareca strepera")))
            let again = try await store.taxa(); XCTAssertEqual(again.count, 1, "the same species is reused")
            let observations = try await store.observations(), numbered = try await store.initializedLifeDexPeople()
            XCTAssertTrue(observations.isEmpty); XCTAssertTrue(numbered.isEmpty)
        }
    }

    /// A species named on an original counts in the atlas by itself, from the day that was taken; taken back, it is out again.
    func testASpeciesNamedOnAnOriginalJoinsTheAtlasWithoutAChecklist() async throws {
        try await withStore { _, store, a, b in
            _ = try await store.decideOriginals([original("DSC_5", "2026-11-19T13:00:00"), original("DSC_6", "2026-11-20T08:00:00")], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            let king = try await store.decideOriginals([original("DSC_1", "2026-10-02T09:30:00")], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")))
            _ = try await store.autoAdmitLifeDex(personIDs: [a.id, b.id])
            func atlas() async throws -> [String] { try await store.personalLifeDex(personID: a.id).entries.map { "\($0.number ?? 0) " + $0.taxon.fields.scientificName + " " + ($0.state.discovery?.firstKnownOn ?? "-") } }
            var now = try await atlas(); XCTAssertEqual(now, ["1 Alcedo atthis 2026-10-02", "2 Mareca strepera 2026-11-19"])
            let first = try await store.personalLifeDex(personID: a.id).entries[0]
            XCTAssertTrue(first.state.photographed); XCTAssertFalse(first.state.observed); XCTAssertEqual(first.state.evidence.map(\.kind), [.original]); XCTAssertEqual(first.state.reviewReasons, [])
            let others = try await store.personalLifeDex(personID: b.id).entries; XCTAssertTrue(others.isEmpty, "the other member did not take them")
            let questions = try await store.lifeDexOverview(personIDs: [a.id], reviewPersonIDs: [a.id]).questions; XCTAssertTrue(questions.isEmpty)
            _ = try await store.undoOriginalDecision(batchID: king.batchID); _ = try await store.autoAdmitLifeDex(personIDs: [a.id])
            now = try await atlas(); XCTAssertEqual(now, ["1 Mareca strepera 2026-11-19"])
            // Hundreds of a species leave one line behind, and one more changes nothing.
            let more = (10...40).map { original("DSC_\($0)", "2026-11-21T08:00:\($0)") }
            _ = try await store.decideOriginals(more, personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            let written = try await store.autoAdmitLifeDex(personIDs: [a.id]); XCTAssertNil(written)
            let duck = try await store.personalLifeDex(personID: a.id).entries[0]; XCTAssertEqual(duck.state.evidence.count, 1)
        }
    }

    /// Naming originals never moves the numbers of species that a checklist has: neither by the day nor by the time of day.
    func testNamingOriginalsLeavesTheNumbersOfAChecklistAlone() async throws {
        try await withStore { _, store, a, _ in
            // Both are made known by an original of another day, so that the checklist can name them.
            let known = try await store.decideOriginals([original("A")], personID: a.id, choice: .label(label("gadwal", "Mareca strepera"))), also = try await store.decideOriginals([original("B")], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")))
            _ = try await store.undoOriginalDecision(batchID: also.batchID); _ = try await store.undoOriginalDecision(batchID: known.batchID)
            let taxa = try await store.taxa()
            for taxon in taxa {
                var fields = ObservationFields(observedOn: "2026-11-19"); fields.taxonID = taxon.id; fields.identificationStatus = .confirmed; fields.count = .exact(1)
                _ = try await store.createObservation(fields, observerIDs: [a.id])
            }
            _ = try await store.autoAdmitLifeDex(personIDs: [a.id])
            func atlas() async throws -> [String] { try await store.personalLifeDex(personID: a.id).entries.map(\.taxon.fields.scientificName) }
            let before = try await atlas(); XCTAssertEqual(before, ["Alcedo atthis", "Mareca strepera"])
            // The second of them photographed first thing that day.
            _ = try await store.decideOriginals([original("C", "2026-11-19T05:00:00")], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            _ = try await store.autoAdmitLifeDex(personIDs: [a.id])
            let after = try await atlas(); XCTAssertEqual(after, before)
            let duck = try await store.personalLifeDex(personID: a.id).entries[1]; XCTAssertTrue(duck.state.observed && duck.state.photographed)
        }
    }

    func testConfirmedOriginalsListEachMembersSpeciesAndTheCoverIsTheBestStarThenTheLatest() async throws {
        try await withStore { _, store, a, b in
            let shots = [original("DSC_1", "2026-11-19T13:00:00"), original("DSC_2", "2026-11-19T14:00:00", sub: "10"), original("DSC_3", "2026-11-19T15:00:00", sub: "20")]
            _ = try await store.decideOriginals(shots, personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            _ = try await store.decideOriginals([shots[2]], personID: a.id, choice: .notBird)
            _ = try await store.decideOriginals([original("DSC_9")], personID: b.id, choice: .label(label("comkin1", "Alcedo atthis")))
            let mine = try await store.confirmedOriginals(personIDs: [a.id])
            XCTAssertEqual(mine.map(\.path), ["A/DSC_2.NEF", "A/DSC_1.NEF"], "newest first; DSC_3 is now not a bird")
            XCTAssertEqual(Set(mine.map(\.personID)), [a.id])
            let both = try await store.confirmedOriginals(personIDs: [a.id, b.id]); XCTAssertEqual(both.count, 3)
            let gadwal = Set(mine.map(\.taxonID)), theirs = try await store.confirmedOriginals(personIDs: [a.id, b.id], taxonIDs: gadwal), nobodys = try await store.confirmedOriginals(personIDs: [a.id], taxonIDs: [])
            XCTAssertEqual(theirs, mine, "only the species asked for"); XCTAssertTrue(nobodys.isEmpty)
            // What a finished photo may have been made of: by a word of its name and its day, or all of a day.
            let named = try await store.confirmedOriginals(personID: a.id, shots: [["dsc_1", "2026-11-19"], ["DSC_2", "2026-11-18"], ["DSC_3", "2026-11-19"], ["DSC_9", "2026-11-19"]])
            XCTAssertEqual(named.map(\.path), ["A/DSC_1.NEF"], "whatever the case; not of another day, not a bird, not another member's")
            let day = try await store.confirmedOriginals(personID: a.id, days: ["2026-11-19"]), none = try await store.confirmedOriginals(personID: a.id, days: ["2026-11-18"])
            XCTAssertEqual(day, mine); XCTAssertTrue(none.isEmpty)

            let unrated: (ConfirmedOriginal) -> Int? = { _ in nil }, all: (ConfirmedOriginal) -> Bool = { _ in true }
            XCTAssertEqual(ConfirmedOriginal.cover(mine, rating: unrated, exists: all)?.path, "A/DSC_2.NEF", "no stars: the latest")
            XCTAssertEqual(ConfirmedOriginal.cover(mine, rating: { $0.path == "A/DSC_1.NEF" ? 4 : 2 }, exists: all)?.path, "A/DSC_1.NEF", "more stars win")
            XCTAssertEqual(ConfirmedOriginal.cover(mine, rating: { $0.path == "A/DSC_2.NEF" ? -1 : nil }, exists: all)?.path, "A/DSC_1.NEF", "a rejected one never")
            XCTAssertEqual(ConfirmedOriginal.cover(mine, rating: unrated, exists: { $0.path != "A/DSC_2.NEF" })?.path, "A/DSC_1.NEF", "a missing file is passed over")
            XCTAssertNil(ConfirmedOriginal.cover(mine, rating: unrated, exists: { _ in false }))
            XCTAssertEqual(ConfirmedOriginal.cover(mine, rating: unrated, quality: { $0.path == "A/DSC_1.NEF" ? -2 : nil }, exists: all)?.path, "A/DSC_1.NEF", "a measured photo before an unmeasured one")
            XCTAssertEqual(ConfirmedOriginal.cover(mine, rating: { $0.path == "A/DSC_2.NEF" ? 1 : nil }, quality: { $0.path == "A/DSC_1.NEF" ? 3 : 0 }, exists: all)?.path, "A/DSC_2.NEF", "stars before the score")
            XCTAssertEqual(ConfirmedOriginal.cover(mine, rating: unrated, confidence: { $0.path == "A/DSC_1.NEF" ? 0.9 : 0.4 }, exists: all)?.path, "A/DSC_1.NEF", "the surer reading before the later one")
            XCTAssertEqual(ConfirmedOriginal.ranked(mine, rating: { $0.path == "A/DSC_1.NEF" ? 4 : 2 }, exists: all).map(\.path), ["A/DSC_1.NEF", "A/DSC_2.NEF"], "in the order the cover is chosen")
            XCTAssertEqual(ConfirmedOriginal.ranked(mine, rating: unrated, exists: all).map(\.path), ["A/DSC_2.NEF", "A/DSC_1.NEF"], "no stars: the latest first")
        }
    }

    func testChangingAndUndoingRestoresTheEarlierDecisionAndRefusesStaleUndo() async throws {
        try await withStore { _, store, a, _ in
            let shots = [original("DSC_1"), original("DSC_2", sub: "10")], key = OriginalIdentity(shots[0])!, key2 = OriginalIdentity(shots[1])!
            let first = try await store.decideOriginals(shots, personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            let second = try await store.decideOriginals([shots[0]], personID: a.id, choice: .notBird)
            var now = try await store.originalDecisions(personID: a.id)
            XCTAssertEqual(now[key]?.first?.isBird, false); XCTAssertEqual(now[key2]?.first?.taxon?.scientificName, "Mareca strepera")
            do { _ = try await store.undoOriginalDecision(batchID: first.batchID); XCTFail() } catch { XCTAssertEqual(error as? OriginalDecisionError, .stale) }
            _ = try await store.undoOriginalDecision(batchID: second.batchID)
            now = try await store.originalDecisions(personID: a.id); XCTAssertEqual(now[key]?.first?.taxon?.scientificName, "Mareca strepera")
            do { _ = try await store.undoOriginalDecision(batchID: second.batchID); XCTFail() } catch { XCTAssertEqual(error as? OriginalDecisionError, .stale) }
            _ = try await store.undoOriginalDecision(batchID: first.batchID)
            now = try await store.originalDecisions(personID: a.id); XCTAssertTrue(now.isEmpty)
            let health = try await store.checkHealth(); XCTAssertTrue(health.isHealthy)
        }
    }

    func testSpeciesIsNeverGuessedAcrossTaxonomyChanges() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let store = try await LibraryStore.openWithFamily(root: temp.url.appendingPathComponent("Library")), person = try await store.snapshot().people[0]
        do { _ = try await store.decideOriginals([original("A")], personID: person.id, choice: .label(label("gadwal", "Mareca strepera"))); XCTFail() } catch { XCTAssertEqual(error as? OriginalDecisionError, .missingReference) }
        _ = try await store.installEBirdReference(csv: reference(), filename: "eBird_Taxonomy_v2026.csv")
        do { _ = try await store.decideOriginals([original("A")], personID: person.id, choice: .label(label("blwthr1", "Myophonus caeruleus"))); XCTFail() } catch { XCTAssertEqual(error as? OriginalDecisionError, .taxonomyChanged("blwthr1")) }
        var unresolved = TaxonFields(scientificName: "Mareca strepera"); unresolved.rank = .species
        let taxon = try await store.saveTaxon(unresolved)
        do { _ = try await store.decideOriginals([original("A")], personID: person.id, choice: .label(label("gadwal", "Mareca strepera"))); XCTFail() } catch { XCTAssertEqual(error as? OriginalDecisionError, .ambiguousSpecies("Mareca strepera")) }
        do { _ = try await store.decideOriginals([original("A")], personID: person.id, choice: .taxon(taxon.id)); XCTFail() } catch { XCTAssertEqual(error as? OriginalDecisionError, .ambiguousSpecies("Mareca strepera")) }
        do { _ = try await store.decideOriginals([OriginalPhoto(path: "A/x.NEF", fileSize: 1, modified: 1, capturedAt: nil)], personID: person.id, choice: .notBird); XCTFail() } catch { XCTAssertEqual(error as? OriginalDecisionError, .missingTime) }
        let decisions = try await store.originalDecisions(personID: person.id); XCTAssertTrue(decisions.isEmpty, "a refused decision leaves nothing behind")
        try await store.close()
    }

    func testWorksInheritInEitherOrderAndFollowChangesAndUndo() async throws {
        try await withStore { temp, store, a, b in
            let early = try await importJPEG(store, temp, name: "DSC_1", person: a), stranger = try await importJPEG(store, temp, name: "dsc_1", person: b, color: 90)
            let first = try await store.decideOriginals([original("DSC_1", sub: nil), original("DSC_2", "2026-11-19T14:00:00", sub: nil)], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            XCTAssertEqual(first.worksUpdated, 1)
            var names = try await species(store, early); XCTAssertEqual(names, ["Mareca strepera:confirmed"])
            let detail = try await store.photoDetail(id: early); XCTAssertEqual(detail.photo.fields.identificationStatus, .confirmed)
            names = try await species(store, stranger); XCTAssertTrue(names.isEmpty, "another photographer's file of the same name")
            let late = try await importJPEG(store, temp, name: "DSC_2", person: a, date: "2026:11:19 14:00:00", color: 60)
            names = try await species(store, late); XCTAssertEqual(names, ["Mareca strepera:confirmed"])
            let second = try await store.decideOriginals([original("DSC_1", sub: nil)], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")))
            names = try await species(store, early); XCTAssertEqual(names, ["Alcedo atthis:confirmed"])
            _ = try await store.undoOriginalDecision(batchID: second.batchID)
            names = try await species(store, early); XCTAssertEqual(names, ["Mareca strepera:confirmed"])
            _ = try await store.decideOriginals([original("DSC_1", sub: nil)], personID: a.id, choice: .notBird)
            names = try await species(store, early); XCTAssertTrue(names.isEmpty)
            let cleared = try await store.photoDetail(id: early); XCTAssertEqual(cleared.photo.fields.identificationStatus, .unidentified)
        }
    }

    func testPersonalEditsOnAWorkAlwaysWin() async throws {
        try await withStore { temp, store, a, _ in
            let work = try await importJPEG(store, temp, name: "DSC_1", person: a)
            var king = TaxonFields(scientificName: "Alcedo atthis"); king.rank = .species; king.status = .accepted
            let mine = try await store.saveTaxon(king)
            var edit = PhotoEdit(); edit.taxa = [.identify(mine.id, .candidate)]
            var token = try await store.photoDetail(id: work).editToken; _ = try await store.editPhotos([token], edit: edit)
            _ = try await store.decideOriginals([original("DSC_1", sub: nil)], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            var names = try await species(store, work); XCTAssertEqual(names, ["Alcedo atthis:candidate"], "an existing mark is left alone")
            // An inherited link the person removes stays removed, even when the decision is made again.
            let second = try await importJPEG(store, temp, name: "DSC_9", person: a, date: "2026:11:19 15:00:00", color: 120)
            let shot = original("DSC_9", "2026-11-19T15:00:00", sub: nil)
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            let gadwall = try await store.photoDetail(id: second).taxa[0].taxon.id
            edit = PhotoEdit(); edit.taxa = [.remove(gadwall)]; token = try await store.photoDetail(id: second).editToken; _ = try await store.editPhotos([token], edit: edit)
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            names = try await species(store, second); XCTAssertTrue(names.isEmpty)
            // An inherited link the person has changed is theirs from then on.
            let third = try await importJPEG(store, temp, name: "DSC_12", person: a, date: "2026:11:19 16:00:00", color: 160)
            let other = original("DSC_12", "2026-11-19T16:00:00", sub: nil)
            _ = try await store.decideOriginals([other], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            edit = PhotoEdit(); edit.taxa = [.identify(gadwall, .candidate)]; token = try await store.photoDetail(id: third).editToken; _ = try await store.editPhotos([token], edit: edit)
            _ = try await store.decideOriginals([other], personID: a.id, choice: .notBird)
            names = try await species(store, third); XCTAssertEqual(names, ["Mareca strepera:candidate"])
        }
    }

    /// A work whose species the person changed is theirs; taken back, it follows its original again.
    func testAnUndoneChangeGoesBackToFollowingTheOriginal() async throws {
        try await withStore { temp, store, a, _ in
            let work = try await importJPEG(store, temp, name: "DSC_1", person: a), shot = original("DSC_1", sub: nil)
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            var fields = TaxonFields(scientificName: "Ardea cinerea"); fields.rank = .species; fields.status = .accepted
            let heron = try await store.saveTaxon(fields)
            let done = try await store.identifyPhotos([store.photoDetail(id: work).editToken], as: heron.id, keepingOthers: false)
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")))
            var names = try await species(store, work); XCTAssertEqual(names, ["Ardea cinerea:confirmed"], "what the person chose stays")
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            try await store.undoIdentification(done)
            names = try await species(store, work); XCTAssertEqual(names, ["Mareca strepera:confirmed"])
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")))
            names = try await species(store, work); XCTAssertEqual(names, ["Alcedo atthis:confirmed"])
        }
    }

    func testSameCodeAndNameWithANewConceptIsNotTheSameSpecies() async throws {
        try await withStore { _, store, a, _ in
            _ = try await store.decideOriginals([original("A")], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            let split = String(decoding: reference(), as: UTF8.self).replacingOccurrences(of: "avibase-b", with: "avibase-z")
            _ = try await store.installEBirdReference(csv: Data(split.utf8), filename: "eBird_Taxonomy_v2027.csv")
            do { _ = try await store.decideOriginals([original("B")], personID: a.id, choice: .label(label("gadwal", "Mareca strepera"))); XCTFail() }
            catch { XCTAssertEqual(error as? OriginalDecisionError, .ambiguousSpecies("Mareca strepera")) }
        }
    }

    func testReviewShowsDecisionsAndListsWhatTheChecklistMisses() throws {
        let labels = [label("egret", "Avis egret", index: 0), label("gadwal", "Mareca strepera", index: 1)]
        let photos = (0..<4).map { OriginalPhoto(path: "A/\($0).NEF", fileSize: 1, modified: 1, capturedAt: "2026-11-19T13:0\($0):00") }
        let egret = UUID(), duck = UUID(), strange = UUID()
        func decision(_ id: UUID?, _ name: String?, _ code: String?) -> OriginalDecision { OriginalDecision(taxonID: id, taxon: name.map { TaxonFields(scientificName: $0) }, ebirdCode: code, batchID: UUID(), decidedAt: "") }
        let listed = OutingSpecies(id: "e", taxonID: egret, taxon: nil, originalName: "egret", scientificName: "Avis egret", ebirdCode: "egret", count: 1, hasUncounted: false)
        let review = OutingReview.build(species: [listed], photos: photos, readings: [:], labels: labels, decisions: [
            OriginalIdentity(photos[0])!: [decision(egret, "Avis egret", "egret"), decision(duck, "Mareca strepera", "gadwal")], OriginalIdentity(photos[1])!: [decision(duck, "Mareca strepera", "gadwal")],
            OriginalIdentity(photos[2])!: [decision(strange, "Avis ignota", nil)], OriginalIdentity(photos[3])!: [decision(nil, nil, nil)]])
        // The first photo shows two species: it is listed under both and counted once.
        XCTAssertEqual(review.pending, 0); XCTAssertEqual(review.decidedCount, 4)
        XCTAssertEqual(review.missingFromChecklist.first { $0.decidedTaxon?.scientificName == "Mareca strepera" }?.decidedCount, 2)
        XCTAssertEqual(review.rows(.both).map(\.decidedCount), [1]); XCTAssertEqual(review.notBirds.count, 1); XCTAssertTrue(review.undecided.isEmpty)
        XCTAssertEqual(review.confirmedSpeciesCount, 3, "seen in photos, whatever else the checklist has")
        let listedOnly = OutingSpecies(id: "s", taxonID: UUID(), taxon: nil, originalName: "stint", scientificName: "Calidris minuta", ebirdCode: "stint", count: 3, hasUncounted: false)
        XCTAssertEqual(OutingReview.build(species: [listed, listedOnly], photos: photos, readings: [:], labels: labels, decisions: [OriginalIdentity(photos[0])!: [decision(egret, "Avis egret", "egret")]]).confirmedSpeciesCount, 1)
        XCTAssertEqual(Set(review.missingFromChecklist.compactMap { $0.decidedTaxon?.scientificName }), ["Mareca strepera", "Avis ignota"])
        XCTAssertTrue(review.rows.allSatisfy { $0.openGroups.isEmpty })
    }

    func testAPhotoCanShowSeveralSpeciesAndItsWorkGetsThemAll() async throws {
        try await withStore { temp, store, a, _ in
            let work = try await importJPEG(store, temp, name: "DSC_1", person: a), shot = original("DSC_1", sub: nil), other = original("DSC_2", "2026-11-19T14:00:00", sub: nil)
            _ = try await store.decideOriginals([shot, other], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            let added = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")), adding: true)
            XCTAssertEqual(added.count, 1)
            var names = try await species(store, work); XCTAssertEqual(Set(names), ["Mareca strepera:confirmed", "Alcedo atthis:confirmed"])
            var now = try await store.originalDecisions(personID: a.id)
            XCTAssertEqual(now[OriginalIdentity(shot)!]?.compactMap { $0.taxon?.scientificName }, ["Mareca strepera", "Alcedo atthis"])
            XCTAssertEqual(now[OriginalIdentity(other)!]?.count, 1)
            // Adding the same species again changes nothing.
            let again = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")), adding: true)
            XCTAssertEqual(again.count, 0)
            // Undoing the addition leaves the first species; deciding plainly replaces both.
            _ = try await store.undoOriginalDecision(batchID: added.batchID)
            names = try await species(store, work); XCTAssertEqual(names, ["Mareca strepera:confirmed"])
            let readd = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")), adding: true)
            let replaced = try await store.decideOriginals([shot], personID: a.id, choice: .notBird)
            now = try await store.originalDecisions(personID: a.id); XCTAssertEqual(now[OriginalIdentity(shot)!]?.map(\.isBird), [false])
            names = try await species(store, work); XCTAssertTrue(names.isEmpty)
            // A species added to "not a bird" takes its place.
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")), adding: true)
            now = try await store.originalDecisions(personID: a.id); XCTAssertEqual(now[OriginalIdentity(shot)!]?.compactMap { $0.taxon?.scientificName }, ["Mareca strepera"])
            names = try await species(store, work); XCTAssertEqual(names, ["Mareca strepera:confirmed"])
            do { _ = try await store.undoOriginalDecision(batchID: readd.batchID); XCTFail() } catch { XCTAssertEqual(error as? OriginalDecisionError, .stale) }
            _ = replaced
        }
    }

    func testAPersonalMarkOnAWorkKeepsAddedSpeciesAway() async throws {
        try await withStore { temp, store, a, _ in
            let work = try await importJPEG(store, temp, name: "DSC_1", person: a), shot = original("DSC_1", sub: nil)
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            let gadwall = try await store.photoDetail(id: work).taxa[0].taxon.id
            var edit = PhotoEdit(); edit.taxa = [.identify(gadwall, .candidate)]
            let token = try await store.photoDetail(id: work).editToken; _ = try await store.editPhotos([token], edit: edit)
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")), adding: true)
            let names = try await species(store, work); XCTAssertEqual(names, ["Mareca strepera:candidate"])
        }
    }

    func testWhichOriginalAnExportComesFrom() {
        func from(_ name: String, _ a: String, _ stem: String = "DSC_0182", _ b: String = "54") -> Bool { OriginalIdentity.isWork(named: name, fraction: a, of: stem, fraction: b) }
        for name in ["DSC_0182", "dsc_0182", "DSC_0182-2", "DSC_0182 2", "DSC_0182-Enhanced-NR", "20261119_130000_HC_ZF_DSC_0182", "翠鸟DSC_0182", "DSC_0182翠鸟"] { XCTAssertTrue(from(name, "540"), name) }
        for name in ["DSC_01820", "DSC_018", "XDSC_0182", "翠鸟", "0182", ""] { XCTAssertFalse(from(name, "54"), name) }
        // The next frame of the burst, the same second.
        XCTAssertFalse(from("DSC_0182-2", "59")); XCTAssertFalse(from("DSC_0182", "59"))
        // Without the part of the second on both, only the very same name will do.
        XCTAssertTrue(from("DSC_0182", "")); XCTAssertTrue(from("DSC_0182", "54", "DSC_0182", "")); XCTAssertFalse(from("DSC_0182-2", "")); XCTAssertFalse(from("DSC_0182-2", "54", "DSC_0182", ""))
        XCTAssertTrue(from("DSC_01820_DSC_0182", "54"), "whole further on"); XCTAssertFalse(from("IMG-7", "54", "7"), "too short to tell by")
    }

    /// An export named after its original with something added (a second export, 降噪, a date in front) takes the species
    /// decided on it, before or after, and follows changes; its neighbours in the burst do not.
    func testRenamedExportsTakeTheSpeciesOfTheirOriginal() async throws {
        try await withStore { temp, store, a, b in
            let early = try await importJPEG(store, temp, name: "DSC_1001-2", person: a, sub: "78"), stranger = try await importJPEG(store, temp, name: "DSC_1001-3", person: b, color: 200, sub: "78")
            let first = try await store.decideOriginals([original("DSC_1001")], personID: a.id, choice: .label(label("gadwal", "Mareca strepera"))); XCTAssertEqual(first.worksUpdated, 1)
            let late = try await importJPEG(store, temp, name: "20261119_130000_HC_ZF_DSC_1001", person: a, color: 60, sub: "78")
            let neighbour = try await importJPEG(store, temp, name: "DSC_1001-4", person: a, color: 90, sub: "90")
            for work in [early, late] { let names = try await species(store, work); XCTAssertEqual(names, ["Mareca strepera:confirmed"]) }
            for work in [stranger, neighbour] { let names = try await species(store, work); XCTAssertEqual(names, []) }
            let second = try await store.decideOriginals([original("DSC_1001")], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis"))); XCTAssertEqual(second.worksUpdated, 2)
            for work in [early, late] { let names = try await species(store, work); XCTAssertEqual(names, ["Alcedo atthis:confirmed"]) }
            _ = try await store.undoOriginalDecision(batchID: second.batchID); _ = try await store.undoOriginalDecision(batchID: first.batchID)
            for work in [early, late] { let names = try await species(store, work); XCTAssertEqual(names, []) }
            let works = try await store.outingWorks(personID: a.id, date: "2026-11-19"); XCTAssertEqual(Set(works.compactMap(\.subsecond)), ["78", "90"])
        }
    }

    /// "Not a bird" said of the work itself is the person's own mark too, though it leaves no species behind: a decision on
    /// its original stays away from it. The original's species counts all the same: the mark says nothing of the original.
    func testAWorkMarkedNotABirdTakesNoSpeciesFromItsOriginalWhichCountsByItself() async throws {
        try await withStore { temp, store, a, _ in
            let work = try await importJPEG(store, temp, name: "DSC_1", person: a), shot = original("DSC_1", sub: nil)
            func mark(_ value: Bool) async throws {
                var edit = PhotoEdit(); edit.nonBird = .set(value)
                let token = try await store.photoDetail(id: work).editToken; _ = try await store.editPhotos([token], edit: edit)
            }
            func numbers() async throws -> [[LifeDexEvidenceKind]] { _ = try await store.autoAdmitLifeDex(personIDs: [a.id]); return try await store.personalLifeDex(personID: a.id).entries.map { $0.state.evidence.map(\.kind).sorted { $0.rawValue < $1.rawValue } } }
            try await mark(true)
            let decided = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            XCTAssertEqual(decided.worksUpdated, 0)
            var detail = try await store.photoDetail(id: work); XCTAssertTrue(detail.isNonBird); XCTAssertTrue(detail.taxa.isEmpty)
            var count = try await numbers(); XCTAssertEqual(count, [[.original]], "by the original alone")
            // Added beside another species, or decided again, it still stays away.
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis")), adding: true)
            var names = try await species(store, work); XCTAssertEqual(names, [])
            // The mark taken back: the work follows its original from then on, like any other.
            try await mark(false)
            names = try await species(store, work); XCTAssertEqual(Set(names), ["Mareca strepera:confirmed", "Alcedo atthis:confirmed"])
            detail = try await store.photoDetail(id: work); XCTAssertFalse(detail.isNonBird); XCTAssertEqual(detail.photo.fields.identificationStatus, .confirmed)
            count = try await numbers(); XCTAssertEqual(count, [[.original, .photo], [.original, .photo]])
            // Marked again, the work no longer stands for the two; the decision on the original taken back, nothing does.
            try await mark(true); count = try await numbers(); XCTAssertEqual(count, [[.original], [.original]])
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .notBird)
            count = try await numbers(); XCTAssertEqual(count, [])
        }
    }

    /// An original that shows no bird says so of its finished photos too, as it hands on a species: before or after they come in,
    /// and taken back when it is decided otherwise.
    func testAWorkFollowsItsOriginalInShowingNoBird() async throws {
        try await withStore { temp, store, a, b in
            let early = try await importJPEG(store, temp, name: "DSC_1", person: a, sub: "78"), stranger = try await importJPEG(store, temp, name: "DSC_1", person: b, color: 90, sub: "78"), shot = original("DSC_1")
            func isNonBird(_ id: UUID) async throws -> Bool { try await store.photoDetail(id: id).isNonBird }
            let first = try await store.decideOriginals([shot], personID: a.id, choice: .notBird); XCTAssertEqual(first.worksUpdated, 1)
            let late = try await importJPEG(store, temp, name: "DSC_1-2", person: a, color: 60, sub: "78")
            for work in [early, late] { let said = try await isNonBird(work); XCTAssertTrue(said) }
            var said = try await isNonBird(stranger); XCTAssertFalse(said, "another photographer's file of the same name")
            let again = try await store.decideOriginals([shot], personID: a.id, choice: .notBird); XCTAssertEqual(again.worksUpdated, 0)
            let second = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("gadwal", "Mareca strepera"))); XCTAssertEqual(second.worksUpdated, 2)
            var names = try await species(store, early); said = try await isNonBird(early); XCTAssertEqual(names, ["Mareca strepera:confirmed"]); XCTAssertFalse(said)
            _ = try await store.undoOriginalDecision(batchID: second.batchID)
            names = try await species(store, early); said = try await isNonBird(early); XCTAssertEqual(names, []); XCTAssertTrue(said)
            _ = try await store.undoOriginalDecision(batchID: again.batchID); _ = try await store.undoOriginalDecision(batchID: first.batchID)
            for work in [early, late] { said = try await isNonBird(work); XCTAssertFalse(said) }
        }
    }

    /// What the person says of the work itself stays, whatever is decided on its original.
    func testAPersonsWordOnANonBirdWorkStays() async throws {
        try await withStore { temp, store, a, _ in
            let shot = original("DSC_1", sub: nil), work = try await importJPEG(store, temp, name: "DSC_1", person: a)
            func mark(_ id: UUID, _ value: Bool) async throws {
                var edit = PhotoEdit(); edit.nonBird = .set(value)
                let token = try await store.photoDetail(id: id).editToken; _ = try await store.editPhotos([token], edit: edit)
            }
            func state(_ id: UUID) async throws -> [String] { let detail = try await store.photoDetail(id: id); return detail.isNonBird ? ["-"] : detail.taxa.map(\.taxon.fields.scientificName) }
            // Taken back by hand, it is not made again by the same decision; a species still comes over.
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .notBird); try await mark(work, false)
            var now = try await state(work); XCTAssertEqual(now, [])
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .notBird); now = try await state(work); XCTAssertEqual(now, [])
            _ = try await store.decideOriginals([shot], personID: a.id, choice: .label(label("gadwal", "Mareca strepera"))); now = try await state(work); XCTAssertEqual(now, ["Mareca strepera"])
            // Their own mark, on a work whose original shows no bird either: taken back, it stays off as well.
            let mine = try await importJPEG(store, temp, name: "DSC_2", person: a, date: "2026:11:19 14:00:00", color: 60), other = original("DSC_2", "2026-11-19T14:00:00", sub: nil)
            try await mark(mine, true); _ = try await store.decideOriginals([other], personID: a.id, choice: .notBird)
            try await mark(mine, false); now = try await state(mine); XCTAssertEqual(now, [])
            // And one that is theirs is not taken away with the original's.
            try await mark(mine, true); _ = try await store.decideOriginals([other], personID: a.id, choice: .label(label("gadwal", "Mareca strepera"))); now = try await state(mine); XCTAssertEqual(now, ["-"])
            // A species given and taken back again: it goes on following its original.
            let third = try await importJPEG(store, temp, name: "DSC_3", person: a, date: "2026:11:19 15:00:00", color: 120), last = original("DSC_3", "2026-11-19T15:00:00", sub: nil)
            _ = try await store.decideOriginals([last], personID: a.id, choice: .notBird)
            let gadwall = try await store.photoDetail(id: work).taxa[0].taxon.id, done = try await store.identifyPhotos([store.photoDetail(id: third).editToken], as: gadwall, keepingOthers: false)
            now = try await state(third); XCTAssertEqual(now, ["Mareca strepera"])
            try await store.undoIdentification(done); now = try await state(third); XCTAssertEqual(now, ["-"])
            _ = try await store.decideOriginals([last], personID: a.id, choice: .label(label("comkin1", "Alcedo atthis"))); now = try await state(third); XCTAssertEqual(now, ["Alcedo atthis"])
        }
    }

    /// Originals that were found to show no bird before works were told so: gone through once, and never over what a person said since.
    func testEarlierDecisionsThatShowNoBirdAreHandedOnOnce() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let root = temp.url.appendingPathComponent("Library"), shot = original("DSC_1", sub: nil)
        var store = try await LibraryStore.openWithFamily(root: root); let a = try await store.snapshot().people[0]
        let work = try await importJPEG(store, temp, name: "DSC_1", person: a), plain = try await importJPEG(store, temp, name: "DSC_2", person: a, date: "2026:11:19 14:00:00", color: 60)
        _ = try await store.decideOriginals([shot], personID: a.id, choice: .notBird); try await store.close()
        // As a library of an earlier version is.
        let db = try SQLiteConnection(url: root.appendingPathComponent("atlas.sqlite"), readOnly: false)
        try db.execute("DELETE FROM photo_non_birds"); try db.execute("DELETE FROM library_metadata WHERE key LIKE 'original.inherited.nonbird.%'"); try db.close()
        store = try await LibraryStore.openWithFamily(root: root)
        var said = try await store.photoDetail(id: work).isNonBird; XCTAssertFalse(said)
        var count = try await store.followNonBirdOriginals(); XCTAssertEqual(count, 1)
        said = try await store.photoDetail(id: work).isNonBird; XCTAssertTrue(said); said = try await store.photoDetail(id: plain).isNonBird; XCTAssertFalse(said)
        var edit = PhotoEdit(); edit.nonBird = .set(false); _ = try await store.editPhotos([store.photoDetail(id: work).editToken], edit: edit)
        count = try await store.followNonBirdOriginals(); XCTAssertEqual(count, 0)
        said = try await store.photoDetail(id: work).isNonBird; XCTAssertFalse(said); try await store.close()
    }

    /// A species left on a work that is marked as not a bird (by an earlier version) is no evidence for a number; other
    /// evidence for the same species, its original first of all, still is.
    func testASpeciesLeftOnANonBirdWorkIsNoEvidence() async throws {
        try await withStore { temp, store, a, _ in
            let work = try await importJPEG(store, temp, name: "DSC_1", person: a)
            _ = try await store.decideOriginals([original("DSC_1", sub: nil)], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            var edit = PhotoEdit(); edit.nonBird = .set(true)
            let token = try await store.photoDetail(id: work).editToken; _ = try await store.editPhotos([token], edit: edit)
            let detail = try await store.photoDetail(id: work); XCTAssertTrue(detail.isNonBird); XCTAssertEqual(detail.taxa.count, 1)
            _ = try await store.autoAdmitLifeDex(personIDs: [a.id])
            var kinds = try await store.personalLifeDex(personID: a.id).entries.map { $0.state.evidence.map(\.kind) }; XCTAssertEqual(kinds, [[.original]])
            _ = try await importJPEG(store, temp, name: "DSC_2", person: a, date: "2026:11:19 14:00:00", color: 70)
            _ = try await store.decideOriginals([original("DSC_2", "2026-11-19T14:00:00", sub: nil)], personID: a.id, choice: .label(label("gadwal", "Mareca strepera")))
            _ = try await store.autoAdmitLifeDex(personIDs: [a.id])
            kinds = try await store.personalLifeDex(personID: a.id).entries.map { $0.state.evidence.map(\.kind) }; XCTAssertEqual(kinds, [[.original, .photo]])
        }
    }

    func testV8LibraryIsSnapshottedThenUpgradedAndKeepsDecisionsThroughBackupAndRestore() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let root = temp.url.appendingPathComponent("Library"), layout = LibraryLayout(root: root), manifest = try layout.prepare()
        let db = try SQLiteConnection(url: layout.database); try SchemaMigrator.migrate(db, through: 8); try ConfigurationRepository.seedFamily(db, manifest: manifest)
        let kept = try ArchiveRepository.insert(TaxonFields(scientificName: "Existing taxon"), into: db, origin: manifest.originDeviceID); try db.close()
        let store = try await LibraryStore.openWithFamily(root: root)
        // Before the upgrade the database alone is copied into the library's Snapshots folder, at its old version.
        let snapshots = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Snapshots"), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix("-before-v\(SchemaMigrator.currentVersion).sqlite") }
        XCTAssertEqual(snapshots.count, 1)
        let old = try SQLiteConnection(url: snapshots[0], readOnly: true)
        XCTAssertEqual(try old.query("PRAGMA user_version").first?.integer("user_version"), 8); try old.close()
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: temp.url.path).contains { $0.contains("-BeforeV") }, "no full copy beside the library")
        assertCSVEqual(try await store.snapshot().schemaVersion, SchemaMigrator.currentVersion); assertCSVEqual(try await store.taxa(), [kept])
        _ = try await store.installEBirdReference(csv: reference(), filename: "eBird_Taxonomy_v2026.csv")
        let person = try await store.snapshot().people[0]
        _ = try await store.decideOriginals([original("DSC_1")], personID: person.id, choice: .label(label("gadwal", "Mareca strepera")))
        let before = try await store.originalDecisions(personID: person.id)
        let backup = try await store.createBackup(at: temp.url.appendingPathComponent("Backup"))
        try await store.close()
        let restored = temp.url.appendingPathComponent("Restored"); _ = try LibraryBackup.restore(backup, to: restored)
        let reopened = try await LibraryStore.openWithFamily(root: restored)
        assertCSVEqual(try await reopened.originalDecisions(personID: person.id), before); XCTAssertEqual(before.count, 1)
        let again = ((try? FileManager.default.contentsOfDirectory(atPath: restored.appendingPathComponent("Snapshots").path)) ?? []).filter { $0.contains("-before-v") }
        XCTAssertEqual(again.count, 0, "an up-to-date library is not copied again")
        let health = try await reopened.checkHealth(); XCTAssertTrue(health.isHealthy)
        try await reopened.close()
    }
}
