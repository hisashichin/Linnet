import SwiftUI
import XCTest
@testable import LinnetCore

@MainActor final class LifeDexPresentationTests: XCTestCase {
    var root: URL!
    var app: AppModel!
    override func setUp() async throws {
        root = TestFolder.url.appendingPathComponent("Linnet-LifeDexUI-" + UUID().uuidString)
        app = AppModel(); await app.activateWithFamily(root)
    }
    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: "lifedex.browsing." + root.path)
        try await app.workspace.close(); app = nil
    }
    private func evidence(name: String, person: Person, date: String, className: String = "Aves") async throws -> UUID {
        let store = try await app.workspace.library()
        var f = TaxonFields(scientificName: name); f.status = .accepted; f.lineage.className = className
        let taxon = try await store.createTaxon(f)
        var o = ObservationFields(observedOn: date); o.taxonID = taxon.id; o.identificationStatus = .confirmed
        return try await store.createObservation(o, observerIDs: [person.id]).id
    }
    /// The statistics page's 份完整清单 is the year's complete checklists, two at one place on one day counting two.
    @MainActor func testTheOutingsSearchReadsDatesAsTheWorksWallDoes() {
        XCTAssertTrue(OutingsModel.dateMatches("2026-11-19", "2026-11-19"))
        XCTAssertTrue(OutingsModel.dateMatches("2026-11-19", "2026年11月"))
        XCTAssertTrue(OutingsModel.dateMatches("2026-11-19", "2026"))
        XCTAssertTrue(OutingsModel.dateMatches("2026-11-19", "11月19日"))
        XCTAssertTrue(OutingsModel.dateMatches("2024-11-02", "11月"))
        XCTAssertFalse(OutingsModel.dateMatches("2026-10-19", "2026年11月"))
        XCTAssertFalse(OutingsModel.dateMatches("2026-11-19", "鸥"))
        XCTAssertEqual(PhotoSearch.split("京都 2026 年 11 月"), ["京都", "2026年11月"])
    }
    /// A month's name may be a part of a place's: that place is still found by its whole name and the year.
    @MainActor func testAPlaceNamedLikeAMonthIsFoundWithItsYear() throws {
        let person = try XCTUnwrap(app.snapshot?.people.first)
        func found(_ place: String, _ date: String, _ search: String) -> Bool {
            let outing = Outing(id: OutingKey(personID: person.id, date: date, place: place), person: person, placeName: place, latitude: nil, longitude: nil, regionCode: nil, checklists: [], species: [])
            return PhotoSearch.split(search).allSatisfy { app.outingsModel.matches(outing, $0) }
        }
        XCTAssertTrue(found("Port May Point", "2026-10-03", "Port May 2026")); XCTAssertFalse(found("Port May Point", "2025-10-03", "Port May 2026"))
        XCTAssertTrue(found("Reed Lake", "2026-05-03", "May 2026")); XCTAssertFalse(found("Mayfield Marsh", "2026-10-03", "May 2026"), "a part of a word is no name"); XCTAssertFalse(found("Reed Lake", "2026-10-03", "Mar 2026"))
    }

    func testTextIsSetInTheLanguageItIsWrittenIn() {
        let ja = Locale.Language(identifier: "ja"), en = Locale.Language(identifier: "en"), hant = Locale.Language(identifier: "zh-Hant")
        XCTAssertEqual(AtlasTypesetting.language(of: "つくば市--洞峰公園"), ja)
        XCTAssertEqual(AtlasTypesetting.language(of: "昭和記念公園"), ja, "Japanese forms without kana")
        XCTAssertEqual(AtlasTypesetting.language(of: "台東区--上野恩賜公園", region: "JP-13"), ja)
        XCTAssertNil(AtlasTypesetting.language(of: "杭州市--西湖风景名胜区"), "Simplified Chinese needs nothing")
        XCTAssertNil(AtlasTypesetting.language(of: "白鹡鸰"))
        XCTAssertEqual(AtlasTypesetting.language(of: "台北植物園", region: "TW"), hant)
        XCTAssertEqual(AtlasTypesetting.language(of: "Taito Ward--Ueno Park"), en)
        XCTAssertEqual(AtlasTypesetting.language(of: "Motacilla alba"), en)
        XCTAssertEqual(AtlasTypesetting.region(latitude: 35.64, longitude: 139.76), "JP")
        XCTAssertEqual(AtlasTypesetting.region(latitude: 25.03, longitude: 121.51), "TW")
        XCTAssertNil(AtlasTypesetting.region(latitude: 30.24, longitude: 120.15), "Hangzhou")
    }

    func testTheSecondNameIsOnlyAnotherLanguagesName() {
        var f = TaxonFields(scientificName: "Ardeola bacchus"); f.chineseName = "池鹭"; f.japaneseName = "アカガシラサギ"
        XCTAssertNil(SpeciesSecondNamePreference.off.name(f, primary: "池鹭"))
        XCTAssertEqual(SpeciesSecondNamePreference.japanese.name(f, primary: "池鹭"), "アカガシラサギ")
        // The language already shown first is not repeated; a missing name falls back to eBird's, else none.
        XCTAssertNil(SpeciesSecondNamePreference.chinese.name(f, primary: "池鹭"))
        XCTAssertNil(SpeciesSecondNamePreference.english.name(f, primary: "池鹭"))
        XCTAssertEqual(SpeciesSecondNamePreference.english.name(f, primary: "池鹭") { _ in "Chinese Pond-Heron" }, "Chinese Pond-Heron")
    }

    /// A checklist's own name is the familiar one, but only in the language it is written in: with the interface in Japanese and the
    /// checklists exported in Chinese, eBird's Japanese name is shown, and the other way about.
    func testAChecklistsNameIsShownOnlyInItsOwnLanguage() {
        for (name, language) in [("試験カモメ", NameLanguage.japanese), ("カワセミ", .japanese), ("ｶﾜｾﾐ", .japanese), ("普通翠鸟", .chinese), ("鐵爪鵐", .chinese), ("Grey Heron", .english), ("Héron cendré", .english)] {
            for other in [NameLanguage.chinese, .japanese, .english] { XCTAssertEqual(other.writes(name), other == language, "\(name) \(other)") }
        }
        let chinese = ["tst1": "试验鸥"], japanese = ["tst1": "シケンカモメ"]
        func atlas(_ written: [String], _ language: NameLanguage, _ common: [String: String]) -> String? { LifeDexBrowserModel.localName(EBirdTaxonNames(code: "tst1", checklistNames: written), language: language, common: common) }
        XCTAssertEqual(atlas(["试验海鸥"], .chinese, chinese), "试验海鸥", "as the person knows it"); XCTAssertEqual(atlas(["シケンカモメ（冬）"], .japanese, japanese), "シケンカモメ（冬）")
        XCTAssertEqual(atlas(["试验海鸥"], .japanese, japanese), "シケンカモメ"); XCTAssertEqual(atlas(["シケンカモメ"], .chinese, chinese), "试验鸥")
        XCTAssertEqual(atlas(["Test Gull", "试验海鸥"], .chinese, chinese), "试验海鸥"); XCTAssertEqual(atlas(["Test Gull"], .japanese, japanese), "シケンカモメ")
        XCTAssertNil(atlas(["试验海鸥"], .japanese, [:]), "never given out as Japanese")

        func outing(_ written: String, _ preference: SpeciesNamePreference, _ common: [String: String], code: String? = "tst1", library: String? = nil) -> String {
            var fields = TaxonFields(scientificName: "Avis tentata"); fields.englishName = "Test Gull"; fields.japaneseName = library
            return OutingNames(preference: preference, common: common).species(OutingSpecies(id: "a", taxonID: UUID(), taxon: fields, originalName: written, scientificName: "Avis tentata", ebirdCode: code, count: 1, hasUncounted: false))
        }
        XCTAssertEqual(outing("试验海鸥", .chinese, chinese), "试验海鸥"); XCTAssertEqual(outing("シケンカモメ（冬）", .japanese, japanese), "シケンカモメ（冬）")
        XCTAssertEqual(outing("试验海鸥", .japanese, japanese), "シケンカモメ"); XCTAssertEqual(outing("シケンカモメ", .chinese, chinese), "试验鸥")
        XCTAssertEqual(outing("Test Gull", .chinese, chinese), "试验鸥", "made from photos"); XCTAssertEqual(outing("试验海鸥", .japanese, japanese, library: "テストカモメ"), "テストカモメ", "the library's own first")
        XCTAssertEqual(outing("试验海鸥", .japanese, [:]), "试验海鸥", "better than none"); XCTAssertEqual(outing("试验海鸥", .japanese, japanese, code: nil), "试验海鸥")
        XCTAssertEqual(outing("试验海鸥", .english, [:]), "Test Gull")
        // Just imported and not matched to a species yet: the same, by the code its scientific name has at eBird.
        func unmatched(_ written: String, _ preference: SpeciesNamePreference, _ common: [String: String], code: String? = "tst1") -> String {
            OutingNames(preference: preference, common: common).species(OutingSpecies(id: "name:Avis tentata", taxonID: nil, taxon: nil, originalName: written, scientificName: "Avis tentata", ebirdCode: code, count: 1, hasUncounted: false))
        }
        XCTAssertEqual(unmatched("试验海鸥", .english, ["tst1": "Test Gull"]), "Test Gull"); XCTAssertEqual(unmatched("试验海鸥", .japanese, japanese), "シケンカモメ"); XCTAssertEqual(unmatched("试验海鸥", .chinese, chinese), "试验海鸥", "as the person knows it")
        XCTAssertEqual(unmatched("试验海鸥", .japanese, [:]), "试验海鸥", "better than none"); XCTAssertEqual(unmatched("试验海鸥属未定种", .japanese, japanese, code: nil), "试验海鸥属未定种")
    }

    func testTheYearsCompleteChecklistsAreCountedOneByOne() async throws {
        let people = try XCTUnwrap(app.snapshot?.people), store = try await app.workspace.library()
        let account = try await store.createSourceAccount(SourceAccountFields(personID: people[0].id, source: .ebird, username: "TEST FIXTURE"))
        let headers = ["Submission ID", "Common Name", "Scientific Name", "Count", "Location ID", "Location", "Latitude", "Longitude", "Date", "Time", "Protocol", "Duration (Min)", "All Obs Reported"]
        let rows = [["S_TEST_1", "[TEST]", "Alcedo atthis", "1", "L_TEST", "[TEST] Park", "35.64", "139.76", "2026-11-19", "08:00 AM", "Traveling", "60", "1"],
                    ["S_TEST_2", "[TEST]", "Ardea cinerea", "1", "L_TEST", "[TEST] Park", "35.64", "139.76", "2026-11-19", "03:00 PM", "Traveling", "60", "1"],
                    ["S_TEST_3", "[TEST]", "Corvus corone", "1", "L_TEST_2", "[TEST] Pond", "35.70", "139.90", "2026-11-20", "08:00 AM", "Traveling", "60", "0"]]
        let csv = ([headers] + rows).map { $0.joined(separator: ",") }.joined(separator: "\n")
        let plan = try await store.previewObservationImport(ObservationCSVImporter.parse(Data(csv.utf8)), accountID: account.id, observerIDs: [people[0].id], policy: .keepExisting)
        _ = try await store.importObservations(plan)
        await app.personalLifeDex.load(store: store, root: root, people: people)
        XCTAssertEqual(app.personalLifeDex.outingYears[people[0].id]?["2026"], LifeDexOutingYear(outings: 3, complete: 2),
                       "one outing per checklist; the park's two complete lists count two, the pond's partial one none")
    }

    func testSpeciesActivityNavigationUsesQualifiedSpeciesAndCurrentPerspective() async throws {
        let people = try XCTUnwrap(app.snapshot?.people), store = try await app.workspace.library()
        let id = try await evidence(name: "Activity navigation species", person: people[0], date: "2020-01-01")
        let observation = try await store.observations().first { $0.id == id }!
        let taxon = try XCTUnwrap(observation.fields.taxonID)
        _ = try await store.assessLifeDexEvidence([LifeDexEvidenceSelection(kind: .observation, recordID: id)], disposition: .verified, reason: "Isolated navigation test")
        let preview = try await store.previewPersonalLifeDex(personIDs: [people[0].id]); _ = try await store.applyPersonalLifeDex(previewID: preview.id)
        app.selectedPersonID = people[0].id
        await app.personalLifeDex.load(store: store, root: root, people: people)
        // Both pages take the name the species' page shows.
        let name = try XCTUnwrap(app.speciesName(taxon)); XCTAssertEqual(name, "Activity navigation species")
        app.showSpeciesOutings(taxon)
        XCTAssertEqual(app.selection,.outings); XCTAssertEqual(app.outingRequest,.species(taxon, name: name)); XCTAssertEqual(app.selectedPersonID,people[0].id)
        await app.showSpeciesActivityPhotos(taxon)
        // The species' name goes into the wall's search and only that species counts. No hidden filters are left behind for 清除 to miss.
        XCTAssertEqual(app.selection,.photos)
        XCTAssertEqual(app.photoOnlySpecies, taxon); XCTAssertEqual(app.photoFilter.search, name); XCTAssertFalse(app.hasPhotoFilters)
        app.photoFilter.search = ""
        XCTAssertNil(app.photoOnlySpecies, "clearing or changing the search is an ordinary search again")
        XCTAssertNil(app.photoFilter.lifeDexEvidenceOnly); XCTAssertNil(app.photoFilter.mediaRole)
        XCTAssertEqual(app.photoTotal,0); XCTAssertEqual(app.selectedPersonID,people[0].id)
    }

    func testCompactCardNumbersKeepEachActualPersonalLedgerOnOneLine() async throws {
        let people = try XCTUnwrap(app.snapshot?.people), store = try await app.workspace.library()
        let hc = try XCTUnwrap(people.first { $0.photographerCode == "HC" }), wc = try XCTUnwrap(people.first { $0.photographerCode == "WC" })
        let first = try await evidence(name: "Alcedo atthis", person: hc, date: "2019-01-01")
        let shared = try await evidence(name: "Vulpes vulpes", person: wc, date: "2020-01-01", className: "Mammalia")
        let taxonID = try await store.observations().first { $0.id == shared }!.fields.taxonID!
        var fields = ObservationFields(observedOn: "2021-01-01"); fields.taxonID = taxonID; fields.identificationStatus = .confirmed
        let hcShared = try await store.createObservation(fields, observerIDs: [hc.id])
        _ = try await store.assessLifeDexEvidence([first, shared, hcShared.id].map { LifeDexEvidenceSelection(kind: .observation, recordID: $0) }, disposition: .verified, reason: "Explicit isolated compact-card validation")
        let plan = try await store.previewPersonalLifeDex(personIDs: [hc.id, wc.id]); _ = try await store.applyPersonalLifeDex(previewID: plan.id)
        let browser = app.personalLifeDex; await browser.load(store: store, root: root, people: people)
        // The card label is built from every member's entries the model reads; each member then sees only their own.
        let sharedCard = try XCTUnwrap(browser.records.first { $0.id == taxonID })
        XCTAssertEqual(LifeDexCardIdentity.label(entries: sharedCard.entries), "HC No. 0002 · WC No. 0001")
        let single = try XCTUnwrap(browser.records.first { $0.id != taxonID })
        XCTAssertEqual(LifeDexCardIdentity.label(entries: single.entries), "HC No. 0001")
        XCTAssertFalse(LifeDexCardIdentity.label(entries: sharedCard.entries).contains("\n"))
        XCTAssertTrue(sharedCard.entries.allSatisfy { $0.state.observed && !$0.state.photographed })
    }
    /// Automatic admission (2026-11-28): a refresh confirms a member's own evidence and numbers new species;
    /// a second refresh changes nothing; evidence with another question (no confirmed identification) stays out.
    func testRefreshAdmitsOwnEvidenceOnceAndLeavesQuestionsForReview() async throws {
        let people = try XCTUnwrap(app.snapshot?.people), h = people[0], store = try await app.workspace.library()
        let id = try await evidence(name: "Alcedo atthis", person: h, date: "2020-01-01")
        var unsure = ObservationFields(observedOn: "2021-05-01")
        unsure.taxonID = try await store.createTaxon({ var f = TaxonFields(scientificName: "Ardea cinerea"); f.status = .accepted; f.lineage.className = "Aves"; return f }()).id
        unsure.identificationStatus = .candidate
        _ = try await store.createObservation(unsure, observerIDs: [h.id])
        await app.refresh()
        var page = try await store.personalLifeDex(personID: h.id)
        XCTAssertTrue(page.isInitialized); XCTAssertEqual(page.entries.map(\.formattedNumber), ["No. 0001"])
        let records = try await store.lifeDexReviewRecords(personIDs: [h.id])
        let record = try XCTUnwrap(records.first { $0.selection.recordID == id })
        XCTAssertEqual(record.assessment?.disposition, .verified)
        await app.refresh()
        page = try await store.personalLifeDex(personID: h.id)
        XCTAssertEqual(page.total, 1)
        let other = try await store.personalLifeDex(personID: people[1].id)
        XCTAssertFalse(other.isInitialized, "a member without evidence is not enrolled empty")
        // The atlas asks this member, and only this one, about the record that was left.
        let browser = app.personalLifeDex; await browser.load(store: store, root: root, people: people)
        browser.personID = h.id
        XCTAssertEqual(browser.openQuestions.map(\.taxon.id), [unsure.taxonID!]); XCTAssertEqual(browser.question(unsure.taxonID!)?.kind, .nameMismatch)
        XCTAssertNil(browser.openQuestions.first?.number)
        browser.personID = people[1].id; XCTAssertTrue(browser.openQuestions.isEmpty)
    }
    /// 待核对: without a record that dates it a species has its card, in its place, and is in no number of species: not the atlas' nor its filters', not on the
    /// way to a milestone. It shows no number either.
    func testASpeciesThatWaitsForAnAnswerIsNotCounted() async throws {
        let people = try XCTUnwrap(app.snapshot?.people), h = people[0], store = try await app.workspace.library()
        var sightings: [UUID] = [], taxa: [UUID] = []
        for index in 1...10 {
            var fields = TaxonFields(scientificName: String(format: "Avis ficta %02d", index)); fields.status = .accepted; fields.lineage.className = "Aves"
            fields.lineage.orderName = index == 3 ? "Ardeiformes ficti" : "Aviformes ficti"
            let taxon = try await store.createTaxon(fields); taxa.append(taxon.id)
            var seen = ObservationFields(observedOn: String(format: "2024-03-%02d", index)); seen.taxonID = taxon.id; seen.identificationStatus = .confirmed
            sightings.append(try await store.createObservation(seen, observerIDs: [h.id]).id)
        }
        _ = try await store.autoAdmitLifeDex(personIDs: [h.id])
        let before = LifeDexBrowserModel(); await before.load(store: store, root: root, people: people); before.personID = h.id
        XCTAssertEqual(before.counted.count, 10); XCTAssertEqual(LifeMilestones.reached(in: before.cards, personID: h.id).map(\.count), [10])
        let db = try SQLiteConnection(url: LibraryLayout(root: root).database)
        try db.execute("UPDATE observations SET identification_status='candidate', revision=revision+1 WHERE id=?", [.text(sightings[2].uuidString)]); try db.close()
        // Written behind the library's back, which only a new reading sees.
        let browser = LifeDexBrowserModel(); await browser.load(store: store, root: root, people: people); browser.personID = h.id
        browser.update(resetPage: true) { $0.sort = .number; $0.direction = .ascending }
        XCTAssertEqual(browser.openQuestions.map(\.taxon.id), [taxa[2]]); XCTAssertNil(browser.openQuestions.first?.number)
        XCTAssertEqual(browser.filtered.map(\.id), taxa, "its card stays where it was")
        XCTAssertEqual(browser.counted.map(\.id).sorted { $0.uuidString < $1.uuidString }, (taxa[..<2] + taxa[3...]).sorted { $0.uuidString < $1.uuidString })
        let waiting = browser.filtered[2], next = browser.filtered[3]
        XCTAssertNil(waiting.number(personID: h.id)); XCTAssertEqual(next.number(personID: h.id), 4, "those after it keep theirs")
        XCTAssertFalse(LifeDexCardIdentity.label(entries: waiting.entries).contains("0003"))
        XCTAssertEqual(LifeMilestones.reached(in: browser.cards, personID: h.id).map(\.count), [], "nine, and one more to the tenth")
        XCTAssertEqual(browser.taxonOptions.map(\.count), [9]); XCTAssertEqual(browser.pictureOptions.map(\.count), [0, 9])
    }
    /// The field in the toolbar follows 图鉴's search wherever it is changed: its ✕ never came, and 清除 on the page left the words standing in it.
    func testTheSearchFieldFollowsTheAtlas() throws {
        app.selection = .species; app.personalLifeDex.personID = app.snapshot?.people.first?.id
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: 320, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = NSHostingView(rootView: AtlasSearchField().environmentObject(app!)); window.orderBack(nil); defer { window.close() }
        func words() -> String? {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            func field(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(field).first }
            return window.contentView.flatMap(field)?.stringValue
        }
        XCTAssertEqual(words(), "")
        app.personalLifeDex.update(resetPage: true) { $0.search = "Anas" }; XCTAssertEqual(words(), "Anas")
        app.personalLifeDex.update(resetPage: true) { $0.search = "" }; XCTAssertEqual(words(), "")
    }
    /// The reasons of 待核对 are read whole in every language: in a row of the list, beside what leads there, and on at most two lines of the page in the smallest window.
    func testEveryReasonFitsWhereItStands() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LinnetApp/Resources/Translations.json")
        try InterfaceLanguage.load(Data(contentsOf: sources)); defer { InterfaceLanguage.use(.chinese) }
        let taxon = Taxon(id: UUID(), fields: TaxonFields(scientificName: "Avis ficta"), metadata: RecordMetadata(createdAt: Date(), updatedAt: Date(), revision: 1, originDeviceID: UUID(), deletedAt: nil))
        func letters(_ size: CGFloat, _ weight: NSFont.Weight = .regular, room: CGFloat = 0) -> [NSAttributedString.Key: Any] { [.font: NSFont.systemFont(ofSize: size, weight: weight), .kern: size * room] }
        for language in [InterfaceLanguage.chinese, .japanese, .english] {
            InterfaceLanguage.use(language)
            for kind in [LifeDexQuestion.Kind.captureTimeMissing, .captureDateConflict, .photoMissing, .taxonomyChanged, .nameMismatch] {
                let question = LifeDexQuestion(personID: UUID(), taxon: taxon, number: nil, kind: kind, photoID: nil)
                // Beside the picture, the gaps and the arrow.
                let answer = (question.answer as NSString).size(withAttributes: letters(11.5, .semibold)).width + 14, list = LifeDexQuestionsButton.width - 12 - 18 - 40 - 39 - answer
                XCTAssertLessThan((question.shortReason as NSString).size(withAttributes: letters(11.5)).width, list, "\(language) \(kind)")
                // One about the classification stands over the page, with all its width.
                guard kind != .taxonomyChanged else { continue }
                let size: CGFloat = language == .chinese ? 15 : 13, column = SpeciesPageGeometry(page: CGSize(width: 920, height: 634)).text, one = (question.reason as NSString).size(withAttributes: letters(size, room: 0.03))
                let two = (SpeciesText.parted(question.reason) as NSString).boundingRect(with: CGSize(width: column, height: 1000), options: .usesLineFragmentOrigin, attributes: letters(size, room: 0.03))
                XCTAssertTrue(one.width <= column || two.height < one.height * 2.5, "\(language) \(kind)")
            }
            // The column of photos in the list of sightings is as wide for three digits as for none, so that the counts beside it stay in line.
            for wide in [true, false] { XCTAssertLessThanOrEqual((SpeciesSightingRow.works(888, wide: wide) as NSString).size(withAttributes: letters(13, room: 0.03)).width, SpeciesSightingRow.worksWidth(wide: wide), "\(language)") }
        }
    }
    /// Each question leads to the page where it is settled.
    func testAnsweringAQuestionGoesWhereItIsSettled() {
        var settings: [AtlasSettingsCategory] = []
        app.answer(.nameMismatch, photoID: nil) { settings.append($0) }
        XCTAssertEqual(app.selection, .inbox); XCTAssertEqual(app.organizeSection, .mappings)
        app.answer(.photoMissing, photoID: UUID()) { settings.append($0) }
        XCTAssertEqual(app.organizeSection, .missingWorks); XCTAssertEqual(settings, [])
        app.answer(.taxonomyChanged, photoID: nil) { settings.append($0) }
        XCTAssertEqual(settings, [.taxonomy])
    }
    func testScopeFiltersSearchGroupsAndPaginationRemainIndependent() async throws {
        let people = try XCTUnwrap(app.snapshot?.people), store = try await app.workspace.library()
        let a = try await evidence(name: "Alcedo atthis", person: people[0], date: "2020-01-01")
        let b = try await evidence(name: "Vulpes vulpes", person: people[1], date: "2021-01-01", className: "Mammalia")
        _ = try await store.assessLifeDexEvidence([a, b].map { LifeDexEvidenceSelection(kind: .observation, recordID: $0) }, disposition: .verified, reason: "Isolated UI scenario")
        let preview = try await store.previewPersonalLifeDex(personIDs: people.map(\.id)); _ = try await store.applyPersonalLifeDex(previewID: preview.id)
        let browser = app.personalLifeDex
        await browser.load(store: store, root: root, people: people)
        XCTAssertEqual(browser.records.count, 2); XCTAssertTrue(browser.records.allSatisfy { $0.representativePhoto == nil })
        browser.personID = people[0].id; browser.update(resetPage: true) { $0.search = "Alcedo"; $0.visibleCount = 1 }
        XCTAssertEqual(browser.filtered.count, 1)
        browser.personID = people[1].id; XCTAssertEqual(browser.state.search, "")
        browser.update(resetPage: true) { $0.year = "1999" }; XCTAssertTrue(browser.filtered.isEmpty, "no outing in that year lists the species")
        browser.personID = people[0].id; XCTAssertEqual(browser.state.search, "Alcedo"); XCTAssertEqual(browser.visible.count, 1)
        browser.personID = people[1].id; browser.clearFilters()
        XCTAssertEqual(browser.filtered.first?.taxon.fields.scientificName, "Vulpes vulpes")
        XCTAssertEqual(browser.filtered.first?.entries.first?.formattedNumber, "No. 0001")
    }
    func testBackupSheetBlocksLibrarySwitchAndNavigationCommands() async throws {
        app.isMaintenancePresented = true
        XCTAssertFalse(app.canActivateLibrary); XCTAssertFalse(app.canChooseLibrary); XCTAssertFalse(app.allowsWorkspaceCommands)
        let original = app.snapshot?.root
        await app.activateWithFamily(root.appendingPathComponent("Other"))
        XCTAssertEqual(app.snapshot?.root, original)
        app.isMaintenancePresented = false
    }
    func testEvidenceLinkOpensTheOwnersOutingAndSwitchesToThem() async throws {
        let people = try XCTUnwrap(app.snapshot?.people)
        let mine = try await evidence(name: "Ardea cinerea", person: people[0], date: "2020-01-02")
        let otherID = try await evidence(name: "Alcedo atthis", person: people[1], date: "2020-01-01")
        app.selectedPersonID = people[0].id
        await app.openOuting(forObservation: mine)
        XCTAssertEqual(app.selection, .outings); XCTAssertEqual(app.selectedPersonID, people[0].id)
        guard case let .outing(key)? = app.outingRequest else { return XCTFail("an outing is requested") }
        XCTAssertEqual(key.personID, people[0].id); XCTAssertEqual(key.date, "2020-01-02")
        app.outingRequest = nil; app.navigate(to: .dashboard)
        await app.openOuting(forObservation: otherID)
        guard case let .outing(other)? = app.outingRequest else { return XCTFail("an outing is requested") }
        XCTAssertEqual(other.personID, people[1].id); XCTAssertEqual(app.selectedPersonID, people[1].id, "there is no joint view: the owner's account opens")
    }
    func testSelectingAndOpeningKeepRealNumbers() async throws {
        let people = try XCTUnwrap(app.snapshot?.people), store = try await app.workspace.library()
        let a = try await evidence(name: "Alcedo atthis", person: people[0], date: "2020-01-01")
        let b = try await evidence(name: "Vulpes vulpes", person: people[0], date: "2021-01-01", className: "Mammalia")
        _ = try await store.assessLifeDexEvidence([a,b].map { LifeDexEvidenceSelection(kind: .observation, recordID: $0) }, disposition: .verified, reason: "Isolated selection test")
        let preview = try await store.previewPersonalLifeDex(personIDs: people.map(\.id)); _ = try await store.applyPersonalLifeDex(previewID: preview.id)
        let browser = app.personalLifeDex; await browser.load(store: store, root: root, people: people)
        let first = try XCTUnwrap(browser.filtered.first), next = try XCTUnwrap(browser.filtered.dropFirst().first)
        browser.select(first.id); XCTAssertTrue(browser.state.path.isEmpty); XCTAssertEqual(browser.selected?.id, first.id)
        browser.select(next.id); browser.openSelected(); XCTAssertEqual(browser.state.path, [next.id])
        XCTAssertEqual(browser.selected?.entries.first?.formattedNumber, "No. 0001")
        browser.update { $0.path = [] }; browser.select(nil); XCTAssertNil(browser.selected)
    }
    func testThreeLanguagePriorityFallbackAndDeduplication() {
        var fields = TaxonFields(scientificName: "Alcedo atthis")
        fields.chineseName = "用户中文名"; fields.japaneseName = "利用者の名前"; fields.englishName = "User name"
        XCTAssertEqual(SpeciesNamePresentation(fields, preference: .japanese).primary, "利用者の名前")
        XCTAssertEqual(SpeciesNamePresentation(fields, preference: .automatic, interfaceLanguages: ["zh-Hans"]).primary, "用户中文名")
        XCTAssertEqual(SpeciesNamePresentation(fields, preference: .automatic, interfaceLanguages: ["ja-JP"]).primary, "利用者の名前")
        fields.chineseName = nil
        XCTAssertEqual(SpeciesNamePresentation(fields, preference: .chinese).primary, "User name")
        fields.japaneseName = "User name"
        XCTAssertTrue(SpeciesNamePresentation(fields, preference: .english).alternatives.isEmpty)
        fields.englishName = nil
        let scientific = SpeciesNamePresentation(fields, preference: .chinese)
        XCTAssertEqual(scientific.primary, "Alcedo atthis"); XCTAssertTrue(scientific.primaryIsScientific)
    }
    func testLifeDexHasNoInspector() {
        app.selection = .species
        app.setInspectorVisible(true)
        XCTAssertFalse(app.supportsInspector); XCTAssertFalse(app.isInspectorPresented)
    }
    func testClosedInspectorStaysClosed() {
        app.selection = .photos
        let key = app.inspectorPreferenceKey, old = UserDefaults.standard.object(forKey: key)
        defer { if let old { UserDefaults.standard.set(old, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        app.selectedPhotoIDs = [UUID()]; defer { app.selectedPhotoIDs = [] }
        app.setInspectorVisible(false); app.selection = .dashboard; app.selection = .photos; XCTAssertFalse(app.isInspectorPresented)
        app.setInspectorVisible(true); app.selection = .dashboard; app.selection = .photos; XCTAssertTrue(app.isInspectorPresented)
    }
}
