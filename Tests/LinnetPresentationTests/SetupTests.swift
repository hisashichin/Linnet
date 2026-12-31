import LinnetCore
import XCTest

@MainActor final class SetupTests: XCTestCase {
    private var folder: URL!
    private var app: AppModel!
    override func setUp() async throws {
        folder = TestFolder.url.appendingPathComponent("Atlas-Setup-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        app = AppModel(); await app.activate(folder.appendingPathComponent("Library"), mode: .create)
    }
    override func tearDown() async throws {
        let library = app.snapshot?.manifest.libraryID.uuidString ?? "-"
        try await app.workspace.close()
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.contains(library) { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: folder)
    }
    private static let header = "Submission ID,Common Name,Scientific Name,Taxonomic Order,Count,State/Province,County,Location ID,Location,Latitude,Longitude,Date,Time,Protocol,Duration (Min),All Obs Reported,Distance Traveled (km),Area Covered (ha),Number of Observers,Breeding Code,Observation Details,Checklist Comments,ML Catalog Numbers"
    private func download(_ rows: [(list: String, name: String, day: String)]) throws -> URL {
        let url = folder.appendingPathComponent("MyEBirdData-\(UUID().uuidString).csv")
        let lines = rows.map { "\($0.list),TEST,\($0.name),1,2,JP-13,,L1,TEST FIXTURE place,35.6,139.7,\($0.day),08:00 AM,eBird - Stationary Count,60,1,,,1,,,," }
        try Data(([Self.header] + lines).joined(separator: "\n").utf8).write(to: url); return url
    }
    private func member(_ name: String, folders: Bool = true) -> SetupModel.Member {
        var member = SetupModel.Member(); member.name = name
        if folders { member.originals = folder.appendingPathComponent(name + "/原片"); member.works = folder.appendingPathComponent(name + "/成片") }
        return member
    }

    func testAssistantShowsOnlyWhileNobodyIsInTheLibrary() async throws {
        XCTAssertNotNil(app.setup); XCTAssertFalse(app.allowsWorkspaceCommands, "menus wait until the assistant ends")
        XCTAssertFalse(AtlasToolbarSlot.hasContext(for: app))
        let family = AppModel(); await family.activateWithFamily(folder.appendingPathComponent("Family"))
        XCTAssertNil(family.setup); XCTAssertFalse(FirstSteps.isOpen(family.snapshot?.manifest.libraryID, family.selectedPersonID), "a library made before has no first steps")
        try await family.workspace.close()
    }

    /// 界面介绍 goes through the rail's pages after 首页 in their order, holds the menus meanwhile, and follows the assistant only.
    func testPagesAreIntroducedInOrderAfterTheAssistant() async throws {
        XCTAssertEqual(PageIntroduction.all.map(\.page), AtlasDestination.pages.filter { $0 != .dashboard })
        app.beginTour(); XCTAssertNil(app.tourStep, "not while the assistant shows")
        let setup = try XCTUnwrap(app.setup); setup.members = [member("Helen Clark")]
        await setup.finish(app, importing: false)
        XCTAssertNil(app.setup); XCTAssertTrue(app.introducesPages)
        app.beginTour(); XCTAssertEqual(app.tourStep, 0); XCTAssertFalse(app.allowsWorkspaceCommands); XCTAssertFalse(app.allowsNavigation)
        app.stepBackInTour(); XCTAssertEqual(app.tourStep, 0)
        app.advanceTour(); app.advanceTour(); app.stepBackInTour(); XCTAssertEqual(app.tourStep, 1)
        for _ in 1..<PageIntroduction.all.count { app.advanceTour() }
        XCTAssertNil(app.tourStep); XCTAssertTrue(app.allowsWorkspaceCommands)
        app.beginTour(); app.endTour(); XCTAssertNil(app.tourStep)
        let family = AppModel(); await family.activateWithFamily(folder.appendingPathComponent("Family2"))
        XCTAssertFalse(family.introducesPages, "a library made before is not introduced"); try await family.workspace.close()
    }

    func testNamesAndFoldersArePutRightBeforeGoingOn() {
        let setup = SetupModel(); setup.step = .members
        setup.advance(); XCTAssertEqual(setup.step, .members); XCTAssertEqual(setup.problem?.text, "请填写名字")
        setup.members[0].name = "Helen Clark"; setup.add(); setup.members[1].name = "helen clark "
        setup.advance(); XCTAssertEqual(setup.problem?.text, "名字重复"); XCTAssertEqual(setup.problem?.member, setup.members[1].id)
        setup.members[1].name = "Wendy Cole"; setup.members[1].originals = folder; setup.members[1].works = folder
        setup.advance(); XCTAssertEqual(setup.problem?.text, "两个文件夹相同")
        setup.members[1].works = nil
        setup.advance(); XCTAssertEqual(setup.step, .display); XCTAssertNil(setup.problem)
    }

    func testStandardFoldersFollowTheNameAndStayInsidePictures() {
        let pictures = URL(fileURLWithPath: "/Users/test/Pictures", isDirectory: true)
        XCTAssertEqual(MemberFolders.standard(.originals, name: " Helen Clark ", in: pictures).path, "/Users/test/Pictures/Linnet/Helen Clark/Originals")
        XCTAssertEqual(MemberFolders.standard(.works, name: "../a/b", in: pictures).path, "/Users/test/Pictures/Linnet/-a-b/Works")
        XCTAssertEqual(MemberFolders.display(URL(fileURLWithPath: "/Volumes/照片/RAW")), "照片 › RAW")
    }

    /// The app was called Nature Atlas Studio until 2026-12-17: photos kept under that name are found where they are.
    func testPhotosUnderTheAppsFirstNameStayWhereTheyAre() throws {
        let pictures = folder.appendingPathComponent("图片-" + UUID().uuidString, isDirectory: true)
        func works() -> String { String(MemberFolders.standard(.works, name: "Lin Mu", in: pictures).path.dropFirst(pictures.path.count)) }
        XCTAssertEqual(works(), "/Linnet/Lin Mu/Works")
        try FileManager.default.createDirectory(at: pictures.appendingPathComponent("Nature Atlas"), withIntermediateDirectories: true)
        XCTAssertEqual(works(), "/Nature Atlas/Lin Mu/Works")
        try FileManager.default.createDirectory(at: pictures.appendingPathComponent("Linnet"), withIntermediateDirectories: true)
        XCTAssertEqual(works(), "/Linnet/Lin Mu/Works")
    }
    /// Nobody is named beforehand, and there is no code until there is a name.
    func testTheFirstMemberIsLeftUnnamed() {
        let setup = SetupModel()
        XCTAssertEqual(setup.members.map(\.name), [""]); XCTAssertTrue(setup.codes.isEmpty)
        setup.members[0].name = "Lin Mu"; XCTAssertEqual(setup.codes[setup.members[0].id], "LM")
    }
    /// The standard folder chosen by hand is not a folder of one's own: nothing to put back, and it follows the name.
    func testChoosingTheStandardFolderIsNotAChoiceOfItsOwn() {
        var member = SetupModel.Member(); member.name = "Lin Mu"
        member.setFolder(.works, MemberFolders.standard(.works, name: "Lin Mu")); XCTAssertNil(member.works)
        member.setFolder(.works, folder); XCTAssertEqual(member.works, folder)
        XCTAssertEqual(MemberFolders.state(folder), "已有文件夹"); XCTAssertEqual(MemberFolders.state(folder.appendingPathComponent("none")), "将新建")
    }
    func testThePagesRememberWhichWayTheyWent() {
        let setup = SetupModel(); setup.advance(); XCTAssertTrue(setup.forward)
        setup.back(); XCTAssertFalse(setup.forward); setup.advance(); XCTAssertTrue(setup.forward)
    }
    /// The review copy and development builds never see, replace or delete the everyday app's keys.
    func testEachCopyOfTheAppKeepsItsOwnKeys() {
        XCTAssertEqual(KeychainScope.service("key", given: nil, bundleID: FormalLibrary.formalBundleID, isFormalBuild: true), "key")
        XCTAssertEqual(KeychainScope.service("key", given: nil, bundleID: "org.natureatlasstudio.review", isFormalBuild: false), "key.review")
        XCTAssertEqual(KeychainScope.service("key", given: nil, bundleID: FormalLibrary.formalBundleID, isFormalBuild: false), "key.development")
        XCTAssertEqual(KeychainScope.service("key", given: "audit", bundleID: nil, isFormalBuild: false), "key.audit")
    }

    func testCodesComeFromNamesInAnyScriptAndAreNeverShared() {
        XCTAssertEqual(PersonCode.suggested(for: "Helen Clark", taken: []), "HC"); XCTAssertEqual(PersonCode.suggested(for: "Helen Clark", taken: ["hc"]), "HC2")
        XCTAssertEqual(PersonCode.suggested(for: "hiroshi", taken: []), "HI"); XCTAssertEqual(PersonCode.suggested(for: "陈华", taken: []), "CH")
        XCTAssertEqual(PersonCode.suggested(for: "🐦", taken: []), "P")
        for name in ["Helen Clark", "陈华", "山田 太郎", "🐦", "José"] { XCTAssertNotNil(PersonCode.suggested(for: name, taken: []).range(of: "^[A-Z0-9]{1,12}$", options: .regularExpression), name) }
    }

    /// The code follows the name until one is typed, never the same for two members, and is what the person is saved with.
    func testATypedCodeIsKeptAndTheOthersStayDifferent() async throws {
        XCTAssertEqual(PersonCode.typed(" helen-chen2026"), "HELENC"); XCTAssertEqual(PersonCode.typed("ｈｃ恒"), "HC")
        let setup = try XCTUnwrap(app.setup)
        setup.members = [member("Helen Clark"), member("Hana Cho")]
        XCTAssertEqual(setup.members.map { setup.codes[$0.id] }, ["HC", "HC2"])
        setup.members[0].name = "Helen"; XCTAssertEqual(setup.members.map { setup.codes[$0.id] }, ["HE", "HC"])
        setup.members[0].code = "HELENC"; setup.members[0].name = "Helen Clark"
        XCTAssertEqual(setup.members.map { setup.codes[$0.id] }, ["HELENC", "HC"], "a typed code no longer follows the name")
        setup.members[1].code = "HELENC"; XCTAssertEqual(SetupModel.problem(in: setup.members)?.text, "代码重复")
        setup.members[1].code = ""; XCTAssertNil(SetupModel.problem(in: setup.members)); XCTAssertEqual(setup.codes[setup.members[1].id], "HC", "emptied, it follows the name again")
        await setup.finish(app, importing: false)
        XCTAssertEqual(Set(app.snapshot?.people.map(\.photographerCode) ?? []), ["HELENC", "HC"])
    }

    func testFinishingWritesMembersFoldersAndDownloadsThenOpensTheFirstSteps() async throws {
        let setup = try XCTUnwrap(app.setup)
        setup.members = [member("Helen Clark"), member("陈华")]
        XCTAssertFalse(FileManager.default.fileExists(atPath: setup.members[0].folder(.originals).path), "nothing is made before the end")
        await setup.read(try download([("S1", "Alcedo atthis", "2026-03-28"), ("S1", "Nycticorax nycticorax", "2026-03-28"), ("S2", "Alcedo atthis hispida", "2026-04-02"), ("S2", "Larus sp.", "2026-04-02")]), for: setup.members[0].id)
        XCTAssertEqual(setup.members[0].summary?.title, "2 次出行 · 2 种"); XCTAssertEqual(setup.members[0].summary?.span, "2026年3月 – 2026年4月")
        await setup.finish(app, importing: true)
        XCTAssertNil(setup.failure); XCTAssertNil(app.setup)
        let people = try XCTUnwrap(app.snapshot?.people)
        XCTAssertEqual(Set(people.map(\.photographerCode)), ["HC", "CH"]); XCTAssertEqual(app.currentPerspectivePerson?.displayName, "Helen Clark")
        let helen = try XCTUnwrap(people.first { $0.photographerCode == "HC" }), other = try XCTUnwrap(people.first { $0.photographerCode == "CH" })
        XCTAssertEqual(app.originalsFolder(helen.id)?.lastPathComponent, "原片"); XCTAssertEqual(app.worksFolder(other.id)?.deletingLastPathComponent().lastPathComponent, "陈华")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(app.worksFolder(helen.id)).path))
        let store = try await app.workspace.library()
        let accounts = try await store.sourceAccounts(); XCTAssertEqual(accounts.map(\.fields.personID), [helen.id]); XCTAssertEqual(accounts.first?.fields.username, "Helen Clark")
        let mine = try await store.outings(personID: helen.id), theirs = try await store.outings(personID: other.id)
        XCTAssertEqual(mine.count, 2); XCTAssertTrue(theirs.isEmpty)
        let library = app.snapshot?.manifest.libraryID
        XCTAssertTrue(FirstSteps.isOpen(library, helen.id)); XCTAssertTrue(FirstSteps.isOpen(library, other.id))
        FirstSteps.finish(try XCTUnwrap(library), helen.id)
        XCTAssertFalse(FirstSteps.isOpen(library, helen.id)); XCTAssertTrue(FirstSteps.isOpen(library, other.id), "each member has their own")
    }

    /// A member added in 设置 later gets the standard folders too, and their code from their name.
    func testAMemberAddedLaterGetsTheStandardFolders() async throws {
        setenv("LINNET_PICTURES_PATH", folder.appendingPathComponent("图片").path, 1); defer { setenv("LINNET_PICTURES_PATH", TestFolder.pictures.path, 1) }
        let family = AppModel(); await family.activateWithFamily(folder.appendingPathComponent("Family"))
        try await family.savePerson(PersonInput(displayName: "TEST Later", photographerCode: "TL"), existing: nil)
        let later = try XCTUnwrap(family.snapshot?.people.first { $0.photographerCode == "TL" }), first = try XCTUnwrap(family.snapshot?.people.first { $0.photographerCode == "HC" })
        XCTAssertEqual(family.worksFolder(later.id)?.path, folder.appendingPathComponent("图片/Linnet/TEST Later/Works").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(family.originalsFolder(later.id)).path))
        XCTAssertNil(family.worksFolder(first.id), "members already there keep what they have")
        let id = try XCTUnwrap(family.snapshot?.manifest.libraryID.uuidString)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.contains(id) { UserDefaults.standard.removeObject(forKey: key) }
        try await family.workspace.close()
    }

    func testAFailedFinishCanBeTriedAgainWithoutNamingAnyoneTwice() async throws {
        let setup = try XCTUnwrap(app.setup)
        setup.members = [member("Helen Clark")]
        let url = try download([("S1", "Alcedo atthis", "2026-03-28")]); await setup.read(url, for: setup.members[0].id)
        try Data("changed".utf8).write(to: url)
        await setup.finish(app, importing: true)
        XCTAssertNotNil(setup.failure); XCTAssertNotNil(app.setup); XCTAssertTrue(setup.membersSaved)
        await setup.finish(app, importing: false)
        XCTAssertNil(app.setup); XCTAssertEqual(app.snapshot?.people.count, 1); XCTAssertEqual(app.snapshot?.inventory.observations, 0)
    }

    func testOnlyAWholeReadableDownloadIsTaken() async throws {
        let setup = SetupModel(), id = setup.members[0].id; setup.members[0].name = "TEST"
        await setup.read(try download([("S1", "Alcedo atthis", "not a day")]), for: id)
        XCTAssertNil(setup.members[0].file); XCTAssertTrue(setup.members[0].fileProblem?.contains("1 行") == true)
        let other = folder.appendingPathComponent("other.csv"); try Data("a,b\n1,2\n".utf8).write(to: other)
        await setup.read(other, for: id); XCTAssertNotNil(setup.members[0].fileProblem); XCTAssertFalse(setup.hasDownload)
        await setup.read(try download([("S1", "Alcedo atthis", "2026-03-28")]), for: id)
        XCTAssertNil(setup.members[0].fileProblem); XCTAssertTrue(setup.hasDownload)
    }

    func testFirstStepsFollowWhatIsThere() {
        var state = FirstStepsState(); XCTAssertEqual(state.current, .checklists); XCTAssertEqual(state.title, "从一份 eBird 清单开始")
        state.works = 3; XCTAssertEqual(state.current, .checklists, "works already in the folder tick their own step only")
        state.outings = 44; state.species = 86; XCTAssertEqual(state.current, .originals); XCTAssertEqual(state.subtitle, "已有 44 次出行 · 86 种")
        state.originals = 1347; XCTAssertEqual(state.current, .identify); XCTAssertEqual(state.originalsLine, "1347 张，尚未归入出行")
        state.placed = 3; XCTAssertEqual(state.originalsLine, "已归入 3 次出行 · 1347 张")
        // One outing identified shows how it goes; finished photos may be left out, and whoever has only those is through as well.
        state.identified = 1; XCTAssertTrue(state.isThrough); XCTAssertNil(state.current); XCTAssertEqual(state.identifyLine, "已鉴定完 1 次出行")
        state.works = 0; XCTAssertEqual(state.current, .works); XCTAssertFalse(state.isThrough); XCTAssertEqual(state.title, "最后，添加后期完成的成片")
        state.originals = 0; state.works = 3; XCTAssertTrue(state.isThrough)
    }
    /// What a step says once it is done, or has come back, and what can be done where nothing can be identified yet.
    func testFirstStepsSayWhatWasAddedAndWhatIsLeft() {
        var state = FirstStepsState(outings: 4, species: 20, originals: 24)
        XCTAssertEqual(state.current, .identify); XCTAssertTrue(state.needsOutings); XCTAssertEqual(state.identifyLine, "照片归入出行后才能鉴定"); XCTAssertEqual(state.subtitle, "已有 4 次出行 · 24 张原片")
        XCTAssertEqual(state.worksLine, "后期处理并导出，确认物种后计入图鉴")
        let person = UUID(); state.placed = 1; state.waiting = 24; state.next = OutingKey(personID: person, date: "2026-12-11", place: "TEST", checklist: "S1")
        XCTAssertFalse(state.needsOutings); XCTAssertEqual(state.identifyLine, "自动识别后逐组确认，确认的鸟种计入图鉴"); XCTAssertEqual(state.subtitle, "已有 4 次出行 · 24 张原片")
        // The outing was done, and a finished photo added to it has no species.
        state.works = 3; state.waiting = 1
        XCTAssertEqual(state.current, .identify); XCTAssertEqual(state.subtitle, "尚有 1 张照片待鉴定"); XCTAssertEqual(state.worksLine, "已添加 3 张")
        // Works alone, of an outing: they are identified on its desk, with or without originals.
        state.placed = 0; XCTAssertFalse(state.needsOutings); state.originals = 0; state.next = nil; XCTAssertFalse(state.needsOutings)
    }

    func testLinnetPictureShowsTheChosenPartWhole() {
        for (crop, size) in [(LinnetPicture.square, CGSize(width: 224, height: 224)), (LinnetPicture.small, CGSize(width: 66, height: 44))] {
            let place = LinnetPicture.place(crop, in: size)
            XCTAssertEqual(crop.midX * place.scale + place.offset.width, size.width / 2, accuracy: 0.01)
            XCTAssertEqual(crop.midY * place.scale + place.offset.height, size.height / 2, accuracy: 0.01)
        }
        // The bird's frame stays inside the picture in the widest and the narrowest card.
        for width in [200.0, 276, 300] {
            let place = LinnetPicture.place(nil, in: CGSize(width: width, height: 150))
            XCTAssertGreaterThan(LinnetPicture.bird.minX * place.scale + place.offset.width, 0); XCTAssertLessThan(LinnetPicture.bird.maxX * place.scale + place.offset.width, width)
            XCTAssertGreaterThan(LinnetPicture.bird.minY * place.scale + place.offset.height, 0); XCTAssertLessThan(LinnetPicture.bird.maxY * place.scale + place.offset.height, 150)
        }
    }

    /// Someone with photos alone has no official table until a bird is confirmed: it is asked for then, once, and a library
    /// kept offline says what is missing instead.
    func testConfirmingABirdAsksForTheOfficialTableWhenThereIsNone() async throws {
        var asked = 0, tries = 0
        let done = try await app.withEBirdReference(fetching: { asked += 1 }) { tries += 1; return "confirmed" }
        XCTAssertEqual(done, "confirmed"); XCTAssertEqual(asked, 0); XCTAssertEqual(tries, 1)
        let library = try await app.workspace.library(); var settings = TaxonomySyncSettings(); settings.offlineOnly = true
        try await library.setTaxonomySyncSettings(settings); tries = 0
        do { _ = try await app.withEBirdReference(fetching: { asked += 1 }) { () -> String in tries += 1; throw OriginalDecisionError.missingReference }; XCTFail("offline") }
        catch { XCTAssertEqual(error as? OriginalDecisionError, .missingReference) }
        XCTAssertEqual(asked, 1); XCTAssertEqual(tries, 1); XCTAssertFalse(app.isSyncingTaxonomy)
        do { _ = try await app.withEBirdReference(fetching: { asked += 1 }) { () -> String in throw OriginalDecisionError.noPhotos }; XCTFail("another error") }
        catch { XCTAssertEqual(error as? OriginalDecisionError, .noPhotos) }
        XCTAssertEqual(asked, 1)
    }
}
