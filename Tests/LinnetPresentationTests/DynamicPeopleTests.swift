import LinnetCore
import SwiftUI
import XCTest

@MainActor final class DynamicPeopleTests: XCTestCase {
    var app: AppModel!
    var root: URL!
    override func setUp() async throws {
        root = TestFolder.url.appendingPathComponent("Atlas-DynamicPeople-" + UUID().uuidString)
        app = AppModel(); await app.activateWithFamily(root)
    }
    override func tearDown() async throws { try await app.workspace.close(); app = nil }
    private func record(_ name: String, date: String, owners: [Person]) async throws -> UUID {
        let store = try await app.workspace.library()
        let taxa = try await store.taxa()
        let taxon: Taxon
        if let existing = taxa.first(where: { $0.fields.scientificName == name }) { taxon = existing }
        else { var fields = TaxonFields(scientificName: name); fields.status = .accepted; fields.lineage.className = "Aves"; taxon = try await store.createTaxon(fields) }
        var fields = ObservationFields(observedOn: date); fields.taxonID = taxon.id; fields.identificationStatus = .confirmed
        let observation = try await store.createObservation(fields, observerIDs: owners.map(\.id))
        _ = try await store.assessLifeDexEvidence([LifeDexEvidenceSelection(kind: .observation, recordID: observation.id)], disposition: .verified, reason: "Explicit isolated dynamic-member evidence")
        return taxon.id
    }
    private func initialize(_ people: [Person]) async throws {
        let store = try await app.workspace.library(), plan = try await store.previewPersonalLifeDex(personIDs: people.map(\.id))
        _ = try await store.applyPersonalLifeDex(previewID: plan.id)
        await app.refresh()
        await app.personalLifeDex.load(store: store, root: root, people: try XCTUnwrap(app.snapshot?.people))
    }
    func testDynamicThirdPersonNoImplicitEnrollmentAndRenameUsesUUID() async throws {
        try await app.savePerson(PersonInput(displayName: "Akira Mori", photographerCode: "AM"), existing: nil)
        let person = try XCTUnwrap(app.perspectivePeople.first { $0.photographerCode == "AM" })
        app.choosePerspective(person.id)
        XCTAssertEqual(app.currentPerspectivePerson?.id, person.id); XCTAssertEqual(app.personalLifeDex.personID, person.id)
        // Adding a member makes their folders, in the tests' own 图片 and not the person's.
        let works = try XCTUnwrap(app.worksFolder(person.id)); XCTAssertTrue(FileManager.default.fileExists(atPath: works.path))
        XCTAssertTrue(works.standardizedFileURL.path.hasPrefix(TestFolder.pictures.standardizedFileURL.path + "/"), works.path)
        let store = try await app.workspace.library()
        let untouched = try await store.personalLifeDex(personID: person.id)
        XCTAssertFalse(untouched.isInitialized); XCTAssertEqual(untouched.total, 0)
        try await app.savePerson(PersonInput(displayName: "Akira M.", photographerCode: "AX"), existing: person)
        let renamed = try XCTUnwrap(app.currentPerspectivePerson)
        XCTAssertEqual(renamed.id, person.id); XCTAssertEqual(renamed.photographerCode, "AX"); XCTAssertEqual(app.perspectiveName, "Akira M.")
        try await app.savePerson(PersonInput(displayName: renamed.displayName, photographerCode: "AX", isActive: false), existing: renamed)
        XCTAssertFalse(app.perspectivePeople.contains { $0.id == person.id })
        XCTAssertEqual(app.selectedPersonID, app.perspectivePeople.first?.id, "there is no joint view: the first member takes over")
        XCTAssertEqual(app.perspectiveName, app.perspectivePeople.first?.displayName)
        let stillUntouched = try await store.personalLifeDex(personID: person.id)
        XCTAssertFalse(stillUntouched.isInitialized)
    }
    /// Somebody is always shown: the last member in use stays so, and one taken out of use can come back.
    func testTheLastMemberInUseStaysInUse() async throws {
        let first = try XCTUnwrap(app.perspectivePeople.first), other = try XCTUnwrap(app.perspectivePeople.last); XCTAssertNotEqual(first.id, other.id)
        XCTAssertFalse(app.isOnlyActive(first))
        var out = PersonInput(other); out.isActive = false; try await app.savePerson(out, existing: other)
        XCTAssertTrue(app.isOnlyActive(first)); XCTAssertFalse(app.isOnlyActive(try XCTUnwrap(app.snapshot?.people.first { $0.id == other.id })), "already out of use")
        var last = PersonInput(first); last.isActive = false
        do { try await app.savePerson(last, existing: first); XCTFail("nobody left") } catch { XCTAssertEqual(error as? AtlasDataError, .invalidField("lastMember")) }
        XCTAssertEqual(app.perspectivePeople.map(\.id), [first.id]); XCTAssertFalse(app.isBusy)
        last.isActive = true; last.displayName = "Mori Aoi"; try await app.savePerson(last, existing: first)
        XCTAssertEqual(app.perspectiveName, "Mori Aoi", "anything else about them can change")
    }
    /// A member added in 设置 has a feather of their own, as those of the first setup have, and keeps it whatever the others choose.
    func testAMemberAddedLaterHasAFeatherToldApartFromTheOthersAndKeepsIt() async throws {
        for index in 0..<3 {
            let before = app.memberFeathers
            try await app.savePerson(PersonInput(displayName: "Member \(index)", photographerCode: "M\(index)"), existing: nil)
            let added = try XCTUnwrap(app.memberFeathers.first { before[$0.key] == nil })
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(before.values.map { MemberFeather.apart($0, added.value) }.min()), MemberFeather.distinct)
            for (id, feather) in before { XCTAssertEqual(app.memberFeathers[id], feather) }
        }
        let all = app.memberFeathers, someone = try XCTUnwrap(app.snapshot?.people.first).id, other = (try XCTUnwrap(all[someone]) + 7) % MemberFeather.count
        try await app.setMemberAvatar(someone, to: .feather(other))
        XCTAssertEqual(app.memberFeathers[someone], other); XCTAssertTrue(app.memberAvatars.isEmpty)
        for (id, feather) in all where id != someone { XCTAssertEqual(app.memberFeathers[id], feather) }
    }
    func testThreeIndependentLedgersBothDirectionsAndMissingBasisRemainComplete() async throws {
        try await app.savePerson(PersonInput(displayName: "Akira Mori", photographerCode: "AM"), existing: nil)
        let members = app.perspectivePeople
        let a = members[0], b = members[1], c = members[2]
        let shared = try await record("Alcedo atthis", date: "2020-01-01", owners: [a,b,c])
        let first = try await record("Anas crecca", date: "2019-01-01", owners: [a])
        let missingB = try await record("Buteo buteo", date: "2018-01-01", owners: [b])
        let missingC = try await record("Corvus corax", date: "2017-01-01", owners: [c])
        try await initialize(members)
        let browser = app.personalLifeDex, store = try await app.workspace.library()
        browser.personID = a.id
        XCTAssertEqual(browser.filtered.map(\.id), [shared,first], "the newest species first")
        browser.update { $0.sort = .number; $0.direction = .descending }
        XCTAssertEqual(browser.filtered.map(\.id), [shared,first])
        browser.personID = b.id; browser.update { $0.sort = .number; $0.direction = .ascending }
        XCTAssertEqual(browser.filtered.map(\.id), [missingB,shared])
        browser.personID = c.id; browser.update { $0.sort = .number; $0.direction = .descending }
        XCTAssertEqual(browser.filtered.map(\.id), [shared,missingC])
        browser.update { $0.search = "Corvus"; $0.visibleCount = 1 }
        XCTAssertEqual(browser.visible.map(\.id), [missingC]); browser.clearFilters(); browser.update { $0.search = "" }
        XCTAssertEqual(Set(browser.records.map(\.id)).count, 4, "every member's cards are read; each member sees only their own")
        for person in members {
            let page = try await store.personalLifeDex(personID: person.id)
            XCTAssertEqual(page.entries.map(\.number), [1,2])
        }
        let renamedInput = PersonInput(displayName: "Renamed Member", photographerCode: "RN")
        try await app.savePerson(renamedInput, existing: a)
        await browser.load(store: store, root: root, people: try XCTUnwrap(app.snapshot?.people))
        browser.personID = a.id
        XCTAssertEqual(browser.state.sort, .number); XCTAssertEqual(browser.state.direction, .descending); XCTAssertEqual(browser.filtered.map(\.id), [shared,first])
        let before = try await store.jointLifeDex(personIDs: members.map(\.id))
        let after = try await store.jointLifeDex(personIDs: members.map(\.id))
        XCTAssertEqual(before.flatMap(\.personalEntries).map(\.id).sorted { $0.uuidString < $1.uuidString }, after.flatMap(\.personalEntries).map(\.id).sorted { $0.uuidString < $1.uuidString })
    }
    func testBrowsingPreferencesPersistPerMemberAndLibrary() async throws {
        let people = app.perspectivePeople
        _ = try await record("Alcedo atthis", date: "2020-01-01", owners: people)
        try await initialize(people)
        let browser = app.personalLifeDex
        browser.personID = people[1].id; browser.update { $0.sort = .number; $0.direction = .descending; $0.visibleCount = 120 }
        browser.personID = people[0].id; browser.update { $0.search = "Alcedo"; $0.sort = .classification }
        app.choosePerspective(people[0].id)
        let reloaded = LifeDexBrowserModel()
        await reloaded.load(store: try await app.workspace.library(), root: root, people: people)
        reloaded.personID = people[1].id; XCTAssertEqual(reloaded.state.sort, .number); XCTAssertEqual(reloaded.state.direction, .descending)
        reloaded.personID = people[0].id; XCTAssertEqual(reloaded.state.search, "", "a search does not outlive the app"); XCTAssertEqual(reloaded.state.sort, .classification)
        let originalRoot = root!, originalID = app.selectedPersonID
        let otherRoot = root.deletingLastPathComponent().appendingPathComponent("Atlas-OtherPeople-" + UUID().uuidString)
        await app.activateWithFamily(otherRoot)
        XCTAssertEqual(app.selectedPersonID, app.perspectivePeople.first?.id)
        XCTAssertTrue(app.memberAvatars.isEmpty); XCTAssertEqual(app.personalLifeDex.state.sort, .number)
        await app.activate(originalRoot, mode: .existing)
        XCTAssertEqual(app.selectedPersonID, originalID); XCTAssertEqual(app.personalLifeDex.personID, originalID)
        XCTAssertEqual(app.personalLifeDex.state.sort, .classification)
    }
    /// A photo of two species is on both their cards, and is one photo in the atlas's own count, filtered or not.
    func testAPhotoOfTwoSpeciesIsCountedOnce() async throws {
        let works = root.deletingLastPathComponent().appendingPathComponent("Atlas-Works-" + UUID().uuidString), person = app.perspectivePeople[0]
        for index in 0..<2 { try writeTestPicture(works.appendingPathComponent("DSC_\(index).jpg"), gray: 0.3 + CGFloat(index) * 0.3, date: "2026:11:18 09:0\(index):00") }
        let key = AppModel.worksKey(library: app.snapshot?.manifest.libraryID, person: person.id)
        defer { UserDefaults.standard.removeObject(forKey: key); try? FileManager.default.removeItem(at: works) }
        await app.setWorksFolder(works, for: person.id)
        let store = try await app.workspace.library(), photos = try await store.readyPhotos(personID: person.id); XCTAssertEqual(photos.count, 2)
        var taxa: [UUID] = []
        for name in ["Alcedo atthis", "Ardea alba"] { var fields = TaxonFields(scientificName: name); fields.rank = .species; fields.status = .accepted; fields.lineage.className = "Aves"; taxa.append(try await store.createTaxon(fields).id) }
        // Both species in the first photo, one of them in the second.
        for (photo, species) in zip(photos, [taxa, [taxa[0]]]) {
            var edit = PhotoEdit(); edit.taxa = species.map { .identify($0, .confirmed) }
            let token = try await store.photoDetail(id: photo.id).editToken; _ = try await store.editPhotos([token], edit: edit)
        }
        await app.refresh()
        await app.personalLifeDex.load(store: store, root: root, people: try XCTUnwrap(app.snapshot?.people))
        let cards = app.personalLifeDex.cards
        XCTAssertEqual(cards.map(\.photoCount).sorted(), [1, 2]); XCTAssertEqual(LifeDexCardRecord.workCount(cards), 2)
        XCTAssertEqual(LifeDexCardRecord.workCount(cards.filter { $0.photoCount == 1 }), 1)
    }
    /// 首页's 打开图鉴 stands beside the count of them all: whatever was filtered or searched, it opens on all; the order stays.
    func testShowingAllLeavesNothingFilteredAway() async throws {
        let people = app.perspectivePeople
        let one = try await record("Alcedo atthis", date: "2020-01-01", owners: [people[0]]); _ = try await record("Ardea alba", date: "2021-01-01", owners: [people[0]])
        try await initialize([people[0]])
        let browser = app.personalLifeDex
        browser.personID = people[0].id; browser.update { $0.search = "Alcedo"; $0.year = "2020"; $0.family = "Alcedinidae"; $0.selectedID = one; $0.path = [one]; $0.sort = .classification }
        XCTAssertTrue(browser.state.hasFilters)
        ScrollMemory.saved["atlas"] = .init(context: people[0].id.uuidString, areas: []); browser.showAll(); XCTAssertNil(ScrollMemory.saved["atlas"], "from the top")
        XCTAssertFalse(browser.state.hasFilters); XCTAssertEqual(browser.state.search, ""); XCTAssertEqual(browser.state.path, []); XCTAssertNil(browser.state.selectedID)
        XCTAssertEqual(browser.filtered.count, 2); XCTAssertEqual(browser.state.sort, .classification)
    }
    func testHoverTransferGraceClickPinAndDismissNeverSelectMember() async throws {
        let controller = AtlasHoverMenuState(openDelay: .milliseconds(10), closeDelay: .milliseconds(25))
        let selected = app.selectedPersonID
        // The look through the works folders that opening a library starts reads the preferences, which takes a quarter of
        // a second in the test tool's own overfull ones: let it finish before counting milliseconds.
        await WorksFolderStatus.shared.firstLook?.value
        controller.triggerHover(true); try await Task.sleep(for: .milliseconds(25))
        XCTAssertTrue(controller.isPresented); XCTAssertFalse(controller.takesKeyboardFocus)
        controller.triggerHover(false); controller.panelHover(true)
        try await Task.sleep(for: .milliseconds(40)); XCTAssertTrue(controller.isPresented)
        controller.panelHover(false); try await Task.sleep(for: .milliseconds(40)); XCTAssertFalse(controller.isPresented)
        controller.openForKeyboard(); controller.triggerHover(false); controller.panelHover(false)
        try await Task.sleep(for: .milliseconds(40)); XCTAssertTrue(controller.isPresented); XCTAssertTrue(controller.takesKeyboardFocus)
        controller.dismiss(); XCTAssertFalse(controller.isPresented)
        controller.triggerHover(true); controller.triggerHover(false)
        try await Task.sleep(for: .milliseconds(40)); XCTAssertFalse(controller.isPresented)
        XCTAssertEqual(app.selectedPersonID, selected)
    }
}
