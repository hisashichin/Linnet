import LinnetCore
import XCTest

@MainActor final class FilterPreferencesTests: XCTestCase {
    func testPagesAndPersonUUIDsRestoreIndependentFiltersWithoutTransientEvidenceRoutes() async throws {
        let app = AppModel()
        let root = TestFolder.url.appendingPathComponent("Atlas-FilterPreferences-" + UUID().uuidString)
        await app.activateWithFamily(root)
        let first = try XCTUnwrap(app.perspectivePeople.first), person = try XCTUnwrap(app.perspectivePeople.dropFirst().first)
        XCTAssertEqual(app.selectedPersonID, first.id, "a library opens on its first member; there is no joint view")
        app.photoFilter.search = "first photo"; app.photoFilter.minimumRating = 3; app.photoFilter.sort = .captured; app.statisticsYear = 2019
        app.choosePerspective(person.id)
        XCTAssertFalse(app.photoFilter.hasFilters); XCTAssertNil(app.statisticsYear, "the next member may have nothing of that year")
        app.photoFilter.search = "personal photo"; app.photoFilter.featuredOnly = true; app.photoFilter.direction = .ascending
        app.photoFilter.observationID = UUID()
        app.choosePerspective(first.id)
        XCTAssertEqual(app.photoFilter.search, "first photo"); XCTAssertEqual(app.photoFilter.minimumRating, 3); XCTAssertEqual(app.photoFilter.sort, .captured)
        app.choosePerspective(person.id)
        XCTAssertEqual(app.photoFilter.search, "personal photo"); XCTAssertTrue(app.photoFilter.featuredOnly); XCTAssertEqual(app.photoFilter.direction, .ascending)
        XCTAssertNil(app.photoFilter.observationID, "opening evidence is not saved as a filter")
        let other = root.deletingLastPathComponent().appendingPathComponent("Atlas-OtherFilters-" + UUID().uuidString)
        await app.activateWithFamily(other)
        XCTAssertEqual(app.photoFilter.search, ""); XCTAssertFalse(app.photoFilter.hasFilters)
        await app.activate(root, mode: .existing)
        XCTAssertEqual(app.selectedPersonID, person.id); XCTAssertEqual(app.photoFilter.search, "personal photo", "kept while the app is open")
        let restored = AppModel(); await restored.activate(root, mode: .existing)
        XCTAssertEqual(restored.photoFilter.search, "", "opened again, nothing is hidden by a search nobody remembers")
        XCTAssertTrue(restored.photoFilter.featuredOnly); XCTAssertEqual(restored.photoFilter.direction, .ascending)
        try await restored.workspace.close(); try await app.workspace.close()
    }

    func testLegacyLifeDexPreferencesDropRetiredFiltersAndClearPreservesSearchAndSort() throws {
        // Retired filters (group, observed, classification, list mode) are dropped, never left hiding species.
        let legacy = Data(#"{"search":"Anas","group":"birds","observedOnly":true,"classification":"Anatidae","sort":"个人编号（降序）","listMode":true}"#.utf8)
        var state = try JSONDecoder().decode(LifeDexBrowsingState.self, from: legacy)
        XCTAssertEqual(state.sort, .number); XCTAssertEqual(state.direction, .descending); XCTAssertFalse(state.hasFilters)
        XCTAssertEqual(try JSONDecoder().decode(LifeDexBrowsingState.self, from: Data(#"{"sort":"学名"}"#.utf8)).sort, .number)
        // Kept by an earlier version, number 1 came first whether anybody had chosen it or not; the newest comes first now, until it is turned round again.
        XCTAssertEqual(try JSONDecoder().decode(LifeDexBrowsingState.self, from: Data(#"{"sort":"个人编号","direction":"ascending"}"#.utf8)).direction, .descending)
        XCTAssertEqual(try JSONDecoder().decode(LifeDexBrowsingState.self, from: Data(#"{"sort":"科学分类","direction":"ascending"}"#.utf8)).direction, .ascending)
        var turned = LifeDexBrowsingState(); XCTAssertEqual(turned.direction, .descending); turned.direction = .ascending
        XCTAssertEqual(try JSONDecoder().decode(LifeDexBrowsingState.self, from: JSONEncoder().encode(turned)).direction, .ascending)
        state.region = "JP-13"; state.year = "2026"; state.family = "Anatidae"; state.pictures = .missing
        let roundTrip = try JSONDecoder().decode(LifeDexBrowsingState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(roundTrip, state); XCTAssertTrue(roundTrip.hasFilters)
        let browser = LifeDexBrowserModel(); browser.personID = UUID()
        browser.update { $0 = state }; browser.clearFilters()
        XCTAssertFalse(browser.state.hasFilters); XCTAssertEqual(browser.state.search, "Anas")
        XCTAssertEqual(browser.state.sort, .number); XCTAssertEqual(browser.state.direction, .descending)
    }

    func testTheLifeListOpensAgainWithoutItsSearchAndOnItsFirstPage() {
        let library = UUID(), root = TestFolder.url.appendingPathComponent("Atlas-Kept-" + UUID().uuidString), person = UUID(), species = UUID()
        let browser = LifeDexBrowserModel(); browser.clearForLibrary(root, libraryID: library); browser.personID = person
        browser.update { $0.search = "野鸭"; $0.path = [species]; $0.year = "2026"; $0.sort = .iucn; $0.scrollID = species; $0.visibleCount = 240 }
        XCTAssertEqual(browser.state.search, "野鸭"); XCTAssertEqual(browser.state.path, [species])
        let again = LifeDexBrowserModel(); again.clearForLibrary(root, libraryID: library); again.personID = person
        XCTAssertEqual(again.state.search, ""); XCTAssertEqual(again.state.path, []); XCTAssertNil(again.state.scrollID); XCTAssertEqual(again.state.visibleCount, 60)
        XCTAssertEqual(again.state.year, "2026"); XCTAssertEqual(again.state.sort, .iucn, "filters and order stay")
    }

    func testTheLifeListsOwnIconClosesTheSpeciesOpenOnIt() async throws {
        let app = AppModel()
        await app.activateWithFamily(TestFolder.url.appendingPathComponent("Atlas-Rail-" + UUID().uuidString))
        app.openPage(.species); app.personalLifeDex.update { $0.search = "野鸭"; $0.path = [UUID()] }
        app.openPage(.photos); app.openPage(.species)
        XCTAssertEqual(app.personalLifeDex.state.path.count, 1, "coming back from another page it is as it was left")
        app.photoBrowserID = UUID(); app.openPage(.species)
        XCTAssertEqual(app.selection, .species); XCTAssertEqual(app.personalLifeDex.state.path, []); XCTAssertEqual(app.personalLifeDex.state.search, "野鸭")
        XCTAssertFalse(app.isViewingPhoto, "a photo of its open large does not stay over the list")
        try await app.workspace.close()
    }

    /// 出行 is narrowed by the kind of checklist and by stars; the menu takes both away and leaves the search, as on the other pages.
    func testTheMenuClearsTheFiltersOfTheOutings() async throws {
        let app = AppModel(), outings = app.outingsModel; defer { outings.checklistKind = .all }
        await app.activateWithFamily(TestFolder.url.appendingPathComponent("Atlas-OutingFilters-" + UUID().uuidString))
        outings.checklistKind = .all; app.openPage(.outings); outings.search = "公園"
        XCTAssertFalse(app.hasCurrentPageFilters, "a search is no filter")
        outings.checklistKind = .complete; XCTAssertTrue(app.hasCurrentPageFilters)
        outings.checklistKind = .all; outings.minimumStars = 3; XCTAssertTrue(app.hasCurrentPageFilters)
        outings.checklistKind = .complete; app.resetCurrentPageFilters()
        XCTAssertFalse(app.hasCurrentPageFilters); XCTAssertEqual(outings.checklistKind, .all); XCTAssertFalse(outings.filtering); XCTAssertEqual(outings.search, "公園")
        try await app.workspace.close()
    }

    func testFilterIndicatorIgnoresSearchAndSortingAndClearRetainsBoth() async throws {
        let app = AppModel()
        let root = TestFolder.url.appendingPathComponent("Atlas-FilterIndicator-" + UUID().uuidString)
        await app.activateWithFamily(root)
        app.photoFilter.search = "duck"; app.photoFilter.sort = .rating; app.photoFilter.direction = .ascending
        XCTAssertFalse(app.hasPhotoFilters)
        app.photoFilter.featuredOnly = true
        XCTAssertTrue(app.hasPhotoFilters)
        app.clearPhotoFilters()
        XCTAssertFalse(app.hasPhotoFilters)
        XCTAssertEqual(app.photoFilter.search, "duck"); XCTAssertEqual(app.photoFilter.sort, .rating); XCTAssertEqual(app.photoFilter.direction, .ascending)
        try await app.workspace.close()
    }
}
