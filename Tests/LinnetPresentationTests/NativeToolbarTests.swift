import AppKit
import LinnetCore
import SwiftUI
import XCTest

@MainActor final class NativeToolbarTests: XCTestCase {
    var model: AppModel!
    var presentation: AtlasToolbarPresentation!
    var coordinator: AtlasNativeToolbar.Coordinator!
    var window: NSWindow!
    let preferenceKeys = ["workspace.inspector.species", "workspace.inspector.species.manual", "workspace.inspector.photos", "workspace.inspector.photos.manual", "workspace.photoListMode", "workspace.inboxListMode"]
    var savedPreferences: [String: Any] = [:]
    override func setUp() async throws {
        for key in preferenceKeys { if let value = UserDefaults.standard.object(forKey: key) { savedPreferences[key] = value } }
        model = AppModel()
        let root = TestFolder.url.appendingPathComponent("Atlas-NativeToolbar-" + UUID().uuidString)
        await model.activateWithFamily(root)
        presentation = AtlasToolbarPresentation()
        coordinator = AtlasNativeToolbar.Coordinator(model: model, presentation: presentation)
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 980, height: 640), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        coordinator.update(scheme: .light); coordinator.attach(to: window)
    }
    override func tearDown() async throws {
        for key in preferenceKeys {
            if let value = savedPreferences[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        coordinator.detach(); window.close(); window = nil; coordinator = nil
        try await model.workspace.close(); model = nil
    }
    func testRepeatedPageChangesKeepOneToolbarAndSameTrailingProfileView() {
        let toolbar = coordinator.toolbar
        let profile = coordinator.cachedItems[AtlasToolbarSlot.profile.identifier]
        let profileView = profile?.view
        let sequence: [AtlasDestination] = [.dashboard, .photos, .species, .dashboard, .species, .outings, .photos, .inbox, .imports]
        for _ in 0..<4 {
            for page in sequence {
                model.selection = page; coordinator.update(scheme: .light)
                XCTAssertTrue(window.toolbar === toolbar)
                XCTAssertEqual(toolbar.items.last?.itemIdentifier, AtlasToolbarSlot.profile.identifier)
                XCTAssertEqual(toolbar.items.filter { $0.itemIdentifier == AtlasToolbarSlot.profile.identifier }.count, 1)
                XCTAssertTrue(coordinator.cachedItems[AtlasToolbarSlot.profile.identifier] === profile)
                XCTAssertTrue(profile?.view === profileView)
                XCTAssertEqual(Set(toolbar.items.map(\.itemIdentifier)).count, toolbar.items.count)
                XCTAssertTrue(toolbar.centeredItemIdentifiers.isEmpty)
            }
        }
        XCTAssertFalse(toolbar.allowsUserCustomization)
        XCTAssertFalse(toolbar.autosavesConfiguration)
    }
    /// The desk covers the list of outings, so the bar drops what only acts on it, and has it back once the desk closes.
    func testTheDeskTakesTheListsControlsOffTheBar() throws {
        let outings = model.outingsModel, list: [AtlasToolbarSlot] = [.search, .pageSort, .pageFilter]
        func shown() -> Set<String> { coordinator.update(scheme: .light); return Set(coordinator.toolbar.items.map(\.itemIdentifier.rawValue)) }
        model.selection = .outings
        XCTAssertTrue(shown().isSuperset(of: list.map(\.identifier.rawValue)))
        var announced: [Bool] = []
        let subscription = outings.deskShown.sink { announced.append($0) }
        let photo = OriginalPhoto(path: "a/DSC_1.NEF", fileSize: 1, modified: 0, capturedAt: "2026-12-02T10:00:00", latitude: nil, longitude: nil, camera: nil)
        outings.openDesk("待鉴定", groups: [OriginalGroup(photos: [photo], cover: photo, coverRegion: nil, candidates: [], decision: nil)])
        XCTAssertTrue(outings.showsDesk); XCTAssertFalse(model.canSearchCurrentPage)
        XCTAssertTrue(shown().isDisjoint(with: list.map(\.identifier.rawValue)))
        // Another page keeps its own search, and an open desk waits behind the map.
        model.selection = .species; XCTAssertTrue(model.canSearchCurrentPage); XCTAssertTrue(shown().contains(AtlasToolbarSlot.search.identifier.rawValue))
        model.selection = .outings; outings.browsing = .map
        XCTAssertFalse(outings.showsDesk); XCTAssertTrue(shown().isSuperset(of: list.map(\.identifier.rawValue)))
        outings.browsing = .list; XCTAssertTrue(outings.showsDesk)
        // A link from another page has to show what it leads to, not a desk left open.
        model.outingRequest = .species(UUID(), name: "TEST"); XCTAssertNil(outings.desk); model.outingRequest = nil
        XCTAssertTrue(model.canSearchCurrentPage); XCTAssertTrue(shown().isSuperset(of: list.map(\.identifier.rawValue)))
        XCTAssertEqual(announced, [false, true, false, true, false])
        withExtendedLifetime(subscription) {}
    }
    /// A page with nothing on it yet has no tools for it either: they come with the first thing to use them on.
    func testAnEmptyPageHasNoTools() async throws {
        let tools: [AtlasToolbarSlot] = [.search, .pageSort, .pageFilter, .photoSize, .inspector]
        func shown() -> [String] { coordinator.update(scheme: .light); let items = Set(coordinator.toolbar.items.map(\.itemIdentifier.rawValue)); return tools.map(\.identifier.rawValue).filter(items.contains) }
        model.selection = .photos
        XCTAssertEqual(shown(), []); XCTAssertFalse(model.canSearchCurrentPage); XCTAssertFalse(model.showsInspector); XCTAssertFalse(model.offersInspector)
        model.selection = .outings
        XCTAssertEqual(shown().count, 3, "not read yet: nothing is taken away before it is known")
        await model.outingsModel.load(model)
        XCTAssertEqual(shown(), []); XCTAssertFalse(model.canSearchCurrentPage)
        // The first outing brings them.
        model.found(.outings, empty: false); XCTAssertEqual(shown().count, 3); XCTAssertTrue(model.canSearchCurrentPage)
        model.selection = .species
        await model.personalLifeDex.load(store: try await model.workspace.library(), root: try XCTUnwrap(model.snapshot?.root), people: model.perspectivePeople)
        XCTAssertTrue(model.personalLifeDex.isKnownEmpty); XCTAssertEqual(shown(), [])
    }
    /// A library that could not be opened leaves the bar with the page's name and the account, whatever page is asked for.
    func testWithoutALibraryTheBarHasNoTools() {
        let closed = AppModel()
        for page in [AtlasDestination.photos, .species, .outings] {
            closed.selection = page
            XCTAssertEqual(AtlasToolbarSlot.items(for: closed), [AtlasToolbarSlot.title.identifier, .flexibleSpace, AtlasToolbarSlot.profile.identifier])
        }
    }
    func testSettingsPresentationIsIdempotentAndPreservesWorkspaceContext() {
        model.selection = .photos
        let photo = UUID()
        model.selectedPhotoID = photo; model.selectedPhotoIDs = [photo]; model.photoScrollAnchorID = photo
        model.speciesNavigation = [UUID()]
        let speciesPath = model.speciesNavigation
        let inspector = model.isInspectorPresented
        let toolbar = coordinator.toolbar, profile = coordinator.cachedItems[AtlasToolbarSlot.profile.identifier]
        var publications = 0
        let subscription = presentation.$isSettingsPresented.dropFirst().sink { _ in publications += 1 }
        for _ in 0..<3 { presentation.showSettings(for: model) }
        XCTAssertTrue(presentation.isSettingsPresented)
        XCTAssertEqual(publications, 1, "Repeated open requests must not present multiple settings sheets")
        presentation.isSettingsPresented = false
        XCTAssertEqual(model.selection, .photos)
        XCTAssertEqual(model.selectedPhotoIDs, [photo]); XCTAssertEqual(model.selectedPhotoID, photo)
        XCTAssertEqual(model.photoScrollAnchorID, photo)
        XCTAssertEqual(model.speciesNavigation, speciesPath)
        XCTAssertEqual(model.isInspectorPresented, inspector)
        coordinator.update(scheme: .light)
        XCTAssertTrue(coordinator.toolbar === toolbar)
        XCTAssertTrue(coordinator.cachedItems[AtlasToolbarSlot.profile.identifier] === profile)
        withExtendedLifetime(subscription) {}
    }
    func testSettingsDoesNotReplaceAnUnfinishedPresentation() {
        presentation.sheet = .pageSearch
        presentation.showSettings(for: model)
        XCTAssertFalse(presentation.isSettingsPresented)
        XCTAssertEqual(presentation.sheet, .pageSearch)
        presentation.sheet = nil
        model.isMaintenancePresented = true
        presentation.showSettings(for: model)
        XCTAssertFalse(presentation.isSettingsPresented)
        model.isMaintenancePresented = false
        presentation.showSettings(for: model)
        XCTAssertTrue(presentation.isSettingsPresented)
        XCTAssertFalse(AtlasToolbarPresentation().isSettingsPresented, "Settings presentation belongs to its window")
    }
    /// The button that stops a backup, a restore or a check is on 资料库: that page does not rest while one goes on.
    func testTheLibraryPageCanStopWhatItBegan() {
        for page in AtlasSettingsCategory.allCases { XCTAssertFalse(model.holdsSettings(page)) }
        model.isMaintaining = true; defer { model.isMaintaining = false }
        for page in AtlasSettingsCategory.allCases { XCTAssertEqual(model.holdsSettings(page), page != .library, page.rawValue) }
        XCTAssertTrue(model.isBusy, "what would change something waits by this"); XCTAssertFalse(model.canChooseLibrary)
        model.isMaintaining = false; model.isEditingArchive = true; XCTAssertTrue(model.holdsSettings(.library)); model.isEditingArchive = false
        model.isSyncingTaxonomy = true; XCTAssertFalse(model.holdsSettings(.taxonomy), "a check only reads"); model.isSyncingTaxonomy = false
        // With no library open one can still be opened, made or restored, and what is this Mac's own can be set.
        let closed = AppModel(); for page in AtlasSettingsCategory.allCases { XCTAssertEqual(closed.holdsSettings(page), [.people, .taxonomy].contains(page), page.rawValue) }
    }
    /// 关于 in the app menu opens 设置 at that page, turns to it when 设置 is already open, and says when neither can happen.
    func testAboutOpensItsPageInSettings() {
        model.isMaintenancePresented = true
        XCTAssertFalse(presentation.showAbout(for: model)); XCTAssertEqual(presentation.settingsPage, .general)
        model.isMaintenancePresented = false
        XCTAssertTrue(presentation.showAbout(for: model)); XCTAssertTrue(presentation.isSettingsPresented)
        XCTAssertEqual(presentation.settingsPage, .about)
        presentation.settingsPage = .library
        XCTAssertTrue(presentation.showAbout(for: model)); XCTAssertEqual(presentation.settingsPage, .about)
    }
    /// The page last looked at is not kept, neither while the app runs nor after it was quit.
    func testSettingsBeginAtTheFirstPageEachTime() {
        presentation.showSettings(for: model); XCTAssertEqual(presentation.settingsPage, .general)
        presentation.settingsPage = .library; presentation.isSettingsPresented = false
        XCTAssertEqual(presentation.settingsPage, .library, "the page does not change under a window that is still closing")
        presentation.showSettings(for: model); XCTAssertEqual(presentation.settingsPage, .general)
        presentation.isSettingsPresented = false
        presentation.showSettings(for: model, at: .people); XCTAssertEqual(presentation.settingsPage, .people, "a button about one of the pages opens that one")
        XCTAssertEqual(AtlasToolbarPresentation().settingsPage, .general)
    }
    /// What the app shows of others is named with a link, and the texts their licenses ask for come with the app.
    func testSourcesAreNamedAndLicenseTextsAreBundled() throws {
        let credits = AtlasCredit.all(redList: "2026-1")
        XCTAssertEqual(credits.map(\.site), ["ebird.org", "iucnredlist.org", "gbif.org", "huggingface.co", "naturalearthdata.com", "lucide.dev", "sparkle-project.org"])
        XCTAssertTrue(credits.allSatisfy { $0.url.scheme == "https" })
        XCTAssertTrue(credits[1].detail.contains("CC BY 4.0")); XCTAssertTrue(credits[2].detail.contains("CC BY 4.0")); XCTAssertTrue(credits[3].detail.contains("CC BY-NC 4.0"))
        XCTAssertEqual(LifeDexBrowserModel.eBirdPage(code: "kenplo1")?.absoluteString, "https://ebird.org/species/kenplo1")
        XCTAssertEqual(LifeDexBrowserModel.eBirdPage(code: "a/../b")?.absoluteString, "https://ebird.org")
        XCTAssertEqual(LifeDexBrowserModel.eBirdPage(code: nil)?.absoluteString, "https://ebird.org")
        // The tests run outside the app, so the files are read where the project takes them from.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let project = try String(contentsOf: root.appendingPathComponent("Linnet.xcodeproj/project.pbxproj"), encoding: .utf8)
        for (license, words) in [(AtlasLicense.birdTrace, "CC BY-NC 4.0"), (.birdTrace, "Apple Inc."), (.iucn, "CC BY 4.0"), (.iucn, "AviList Core Team"), (.lucide, "ISC License"), (.sparkle, "Permission is hereby granted")] {
            let name = license.rawValue + "-LICENSE.txt"
            let text = try String(contentsOf: root.appendingPathComponent("Sources/LinnetApp/Resources/" + name), encoding: .utf8)
            XCTAssertTrue(text.contains(words), name); XCTAssertTrue(project.contains(name), name)
        }
    }
    func testSettingsFitsThePresentingContentAreaAndIgnoresInspectorWidth() {
        for available in [CGSize(width: 980, height: 588), CGSize(width: 1280, height: 768), CGSize(width: 1920, height: 1148)] {
            let size = AtlasSettingsMetrics.size(in: available)
            XCTAssertLessThan(size.width, available.width); XCTAssertLessThan(size.height, available.height)
            XCTAssertGreaterThanOrEqual(size.width - AtlasSettingsMetrics.navigationWidth - 48, 640)
            XCTAssertGreaterThanOrEqual(size.height - AtlasSettingsMetrics.headerHeight, 480)
            XCTAssertLessThanOrEqual(size.width, 1000); XCTAssertLessThanOrEqual(size.height, 720)
        }
    }
    func testShellChromeIsOpaqueUnifiedAndDoesNotMoveNativeControls() {
        func centers() -> [CGPoint] {
            [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap {
                guard let button = window.standardWindowButton($0) else { return nil }
                let rect = button.convert(button.bounds, to: nil)
                return CGPoint(x: rect.midX, y: window.frame.height - rect.midY)
            }
        }
        let before = centers(), frame = window.frame
        for scheme in [ColorScheme.light, .dark, .light] {
            coordinator.update(scheme: scheme)
            XCTAssertTrue(window.titlebarAppearsTransparent)
            XCTAssertEqual(window.titlebarSeparatorStyle, .none)
            XCTAssertEqual(window.backgroundColor, AtlasShellStyle.frameColor(scheme))
            XCTAssertEqual(window.frame, frame)
            XCTAssertEqual(centers(), before)
        }
        XCTAssertGreaterThan(AtlasShellStyle.frameColor(.dark).whiteComponent, AtlasShellStyle.contentColor(.dark).whiteComponent)
        XCTAssertLessThan(AtlasShellStyle.frameColor(.light).whiteComponent, AtlasShellStyle.contentColor(.light).whiteComponent)
        XCTAssertEqual(AtlasShellStyle.frameColor(.dark).alphaComponent, 1)
        XCTAssertEqual(AtlasShellStyle.contentColor(.light).alphaComponent, 1)
    }
    func testShellBreadthObservesNativeChromeWithoutResizingIt() async throws {
        var measured: [CGFloat] = []
        coordinator.onChromeHeightChange = { measured.append($0) }
        let frame = window.frame, toolbar = window.toolbar
        coordinator.reportChromeHeight()
        try await Task.sleep(for: .milliseconds(30))
        let expected = max(AtlasShellStyle.defaultChromeBreadth, window.frame.height - window.contentLayoutRect.maxY)
        XCTAssertEqual(measured, [expected])
        for page in [AtlasDestination.dashboard, .species, .photos, .outings, .statistics] {
            model.selection = page; coordinator.update(scheme: .dark); coordinator.reportChromeHeight()
        }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(measured, [expected], "Identical native chrome must not publish repeated layout changes")
        XCTAssertEqual(window.frame, frame)
        XCTAssertTrue(window.toolbar === toolbar)
        XCTAssertGreaterThanOrEqual(expected, AtlasShellStyle.navigationTargetSize + 8)
    }
    func testInspectorSplitKeepsTheSameNativeContentView() async throws {
        let probe = ShellContentProbe.Record()
        func root(_ inspector: Bool) -> some View {
            AtlasContentSurface {
                AtlasInspectorSplit(isPresented: inspector) { ShellContentProbe(record: probe) }
                    inspector: { Text("Inspector").frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.frame(width: 900, height: 580)
        }
        let host = NSHostingView(rootView: root(false)); window.contentView = host
        host.layoutSubtreeIfNeeded(); _ = host.fittingSize
        try await Task.sleep(for: .milliseconds(30))
        let original = try XCTUnwrap(probe.view)
        for visible in [true, false, true, false] {
            host.rootView = root(visible); host.layoutSubtreeIfNeeded(); _ = host.fittingSize
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertTrue(probe.view === original)
            XCTAssertEqual(probe.creationCount, 1, "Inspector must not recreate the browsing surface")
            XCTAssertTrue(original.window === window)
            XCTAssertGreaterThanOrEqual(original.bounds.width, 360)
        }
    }
    func testShellContainsNativeSplitBelowTheTitlebarSafeArea() async throws {
        let probe = ShellContentProbe.Record()
        XCTAssertFalse(window.styleMask.contains(.fullSizeContentView))
        let root = AtlasAppShell {
            AtlasInspectorSplit(isPresented: false) { ShellContentProbe(record: probe) }
                inspector: { Text("Inspector") }
        }.environmentObject(model)
        let host = NSHostingView(rootView: root)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let content = try XCTUnwrap(probe.view)
        let rect = content.convert(content.bounds, to: nil)
        XCTAssertLessThanOrEqual(rect.maxY, window.contentLayoutRect.maxY + 0.5,
                                 "Native split content must not extend under the native titlebar")
        XCTAssertEqual(rect.minX, AtlasShellStyle.defaultChromeBreadth, accuracy: 0.5)
    }
    func testProfileWidthAndIdentityAreIndependentOfNameSearchAndInspector() async throws {
        model.selection = .species; coordinator.update(scheme: .light)
        let profile = try XCTUnwrap(coordinator.cachedItems[AtlasToolbarSlot.profile.identifier])
        let host = try XCTUnwrap(profile.view)
        let width = try XCTUnwrap(host.constraints.first { $0.firstAttribute == .width && $0.relation == .equal })
        XCTAssertEqual(width.constant, AtlasControlMetrics.profileWidth)
        XCTAssertEqual(profile.visibilityPriority, .high)
        try await model.savePerson(PersonInput(displayName: "A member with a much longer display name 名称较长的成员", photographerCode: "LONG"), existing: nil)
        for id in model.perspectivePeople.map(\.id) {
            model.selectedPersonID = id
            model.pageSearch = "Alcedo atthis"; model.setInspectorVisible(true)
            coordinator.update(scheme: .dark)
            XCTAssertTrue(profile.view === host)
            XCTAssertEqual(width.constant, AtlasControlMetrics.profileWidth)
            XCTAssertEqual(coordinator.toolbar.items.last?.itemIdentifier, profile.itemIdentifier)
        }
        let search = try XCTUnwrap(coordinator.cachedItems[AtlasToolbarSlot.search.identifier]?.view)
        let widths = search.constraints.filter { $0.firstAttribute == .width }
        XCTAssertTrue(widths.contains { $0.relation == .greaterThanOrEqual && $0.constant == AtlasControlMetrics.searchMinimumWidth })
        XCTAssertTrue(widths.contains { $0.relation == .lessThanOrEqual && $0.constant == AtlasControlMetrics.searchPreferredWidth })
        XCTAssertTrue(widths.contains { $0.relation == .equal && $0.constant == AtlasControlMetrics.searchPreferredWidth && $0.priority == .defaultHigh })
        XCTAssertFalse(coordinator.cachedItems[AtlasToolbarSlot.search.identifier] is NSSearchToolbarItem)
        XCTAssertEqual(model.pageSearch, "Alcedo atthis")
        XCTAssertEqual(AtlasControlMetrics.avatarSize, 26)
        XCTAssertEqual(AtlasControlMetrics.profileButtonWidth, 38)
    }
    func testContextItemsAndOverflowKeepActionsAvailableWithoutRebuildingProfile() {
        model.selection = .species; coordinator.update(scheme: .light)
        let toolbar = coordinator.toolbar
        // The atlas: its search, then its order and its filters beside it.
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier), [AtlasToolbarSlot.title.identifier, .flexibleSpace, AtlasToolbarSlot.search.identifier,
                                                           AtlasToolbarSlot.pageSort.identifier, AtlasToolbarSlot.pageFilter.identifier, AtlasToolbarSlot.profile.identifier])
        XCTAssertFalse(toolbar.items.contains { $0.itemIdentifier.rawValue.contains("Separator") })
        if let search = coordinator.cachedItems[AtlasToolbarSlot.search.identifier]?.menuFormRepresentation, let action = search.action {
            XCTAssertTrue(NSApp.sendAction(action, to: search.target, from: search))
            XCTAssertEqual(presentation.sheet, .pageSearch)
            presentation.sheet = nil
        } else { XCTFail("Search must retain an actionable overflow entry") }
        model.personalLifeDex.update { $0.path = [UUID()] }; coordinator.update(scheme: .light)
        XCTAssertFalse(toolbar.items.contains { $0.itemIdentifier == AtlasToolbarSlot.search.identifier }, "a species page has nothing to search")
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier), [AtlasToolbarSlot.speciesBack.identifier, .flexibleSpace, AtlasToolbarSlot.profile.identifier],
                       "a species page's way back takes the page title's place")
        // Over its photos and its sightings it carries the bird's name: in a place too narrow for one, the button stood out at both sides, over the window's own.
        let back = coordinator.cachedItems[AtlasToolbarSlot.speciesBack.identifier]?.view
        XCTAssertTrue(back?.constraints.contains { $0.firstAttribute == .width && $0.relation == .equal && $0.constant >= 300 && $0.priority == .defaultHigh } ?? false)
        XCTAssertLessThanOrEqual(NSHostingController(rootView: AtlasBackButton(title: String(repeating: "白骨顶", count: 30), shortens: true) { }).sizeThatFits(in: CGSize(width: 320, height: 38)).width, 320, "a long name is cut short")
    }

    /// A strip of the home page's cover opens large where it is, with the photos of its day; the page it leads back to is the home page.
    func testAPhotoOfTheCoverIsLookedAtOverTheHomePage() async throws {
        let works = TestFolder.url.appendingPathComponent("Atlas-CoverWorks-" + UUID().uuidString), person = model.perspectivePeople[0]
        for (name, date) in [("DSC_3.jpg", "2026:11:18 16:20:00"), ("DSC_1.jpg", "2026:11:18 07:05:00"), ("DSC_2.jpg", "2026:11:18 09:00:00"), ("DSC_4.jpg", "2026:11:19 00:00:01")] { try writeTestPicture(works.appendingPathComponent(name), gray: 0.4, date: date) }
        let key = AppModel.worksKey(library: model.snapshot?.manifest.libraryID, person: person.id); defer { UserDefaults.standard.removeObject(forKey: key) }
        await model.setWorksFolder(works, for: person.id); await model.refresh()
        let store = try await model.workspace.library(), day = try await store.browsePhotos(HomeStrips.sameDay("2026-11-18T09:00:00", person: person.id), limit: 500, offset: 0).photos, photos = HomeStrips.inTime(day)
        XCTAssertEqual(photos.compactMap(HomeStrips.taken).map { String($0.dropFirst(11).prefix(5)) }, ["07:05", "09:00", "16:20"], "all of that day, none of the next")
        model.selection = .dashboard; model.openPhotoBrowser(photos[1].id, photos: photos); coordinator.update(scheme: .light)
        XCTAssertEqual(coordinator.toolbar.items.map(\.itemIdentifier), [AtlasToolbarSlot.viewerTitle.identifier, .flexibleSpace, AtlasToolbarSlot.inspector.identifier, AtlasToolbarSlot.profile.identifier])
        XCTAssertTrue(model.docksInspector == model.viewerInspectorShown)
        // Its date leads to the outing; back on the home page the photo is there again, and its own icon closes it.
        model.openOuting(OutingKey(personID: person.id, date: "2026-11-18", place: "park", checklist: "S1")); XCTAssertEqual(model.selection, .outings); XCTAssertFalse(model.isViewingPhoto)
        model.openPage(.dashboard); XCTAssertEqual(model.photoBrowserID, photos[1].id); model.openPage(.dashboard); XCTAssertEqual(model.selection, .dashboard); XCTAssertFalse(model.isViewingPhoto)
        // The year in review grows from the cover, which no photo may lie over.
        model.openPhotoBrowser(photos[0].id, photos: photos); model.navigate(to: .statistics); model.showReview()
        XCTAssertEqual(model.selection, .dashboard); XCTAssertFalse(model.isViewingPhoto); XCTAssertTrue(model.wantsReview); model.wantsReview = false
    }

    func testPhotographyToolbarHasSearchSizeAndInspectorAndOrganizeWorksHaveSizeAndInspector() async throws {
        let toolbar = coordinator.toolbar
        // One finished photo: without any, the page has no tools.
        let works = TestFolder.url.appendingPathComponent("Atlas-ToolbarWorks-" + UUID().uuidString), person = model.perspectivePeople[0]
        try writeTestPicture(works.appendingPathComponent("DSC_1.jpg"), gray: 0.4, date: "2026:11:18 09:00:00")
        let key = AppModel.worksKey(library: model.snapshot?.manifest.libraryID, person: person.id); defer { UserDefaults.standard.removeObject(forKey: key) }
        await model.setWorksFolder(works, for: person.id); await model.refresh()
        model.selection = .photos; coordinator.update(scheme: .light)
        let photoItems = toolbar.items.map(\.itemIdentifier)
        // The works wall keeps search, the order, the three-way size switch and the inspector.
        XCTAssertFalse(photoItems.contains(AtlasToolbarSlot.pageFilter.identifier), "the works wall has an order but no filter")
        XCTAssertTrue(photoItems.contains(AtlasToolbarSlot.search.identifier))
        XCTAssertEqual(photoItems.filter { $0 == AtlasToolbarSlot.photoSize.identifier }.count, 1)
        XCTAssertNotNil(coordinator.cachedItems[AtlasToolbarSlot.photoSize.identifier]?.view)
        XCTAssertEqual(coordinator.cachedItems[AtlasToolbarSlot.photoSize.identifier]?.menuFormRepresentation?.submenu?.items.count, 3)
        let search = try XCTUnwrap(photoItems.firstIndex(of: AtlasToolbarSlot.search.identifier))
        let size = try XCTUnwrap(photoItems.firstIndex(of: AtlasToolbarSlot.photoSize.identifier))
        XCTAssertLessThan(search, size, "search, then the size switch")
        let sort = try XCTUnwrap(photoItems.firstIndex(of: AtlasToolbarSlot.pageSort.identifier))
        XCTAssertTrue(search < sort && sort < size, "the order sits between the search and the size switch")
        XCTAssertFalse(photoItems.contains(AtlasToolbarSlot.pageFilter.identifier), "the works wall has an order but no filters")
        XCTAssertEqual(photoItems.last, AtlasToolbarSlot.profile.identifier)
        let profile = coordinator.cachedItems[AtlasToolbarSlot.profile.identifier]
        model.selection = .inbox; model.organizeSection = .csv; coordinator.update(scheme: .dark)
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier), [AtlasToolbarSlot.title.identifier, .flexibleSpace, AtlasToolbarSlot.profile.identifier],
                       "添加 with a file being checked: only its title")
        model.organizeSection = .mappings; coordinator.update(scheme: .dark)
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier), [AtlasToolbarSlot.addBack.identifier, .flexibleSpace, AtlasToolbarSlot.profile.identifier],
                       "a page behind 添加: the way back in place of the title")
        model.organizeSection = .unidentified; coordinator.update(scheme: .dark)
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier), [AtlasToolbarSlot.addBack.identifier, .flexibleSpace, AtlasToolbarSlot.photoSize.identifier,
                                                           AtlasToolbarSlot.inspector.identifier, AtlasToolbarSlot.profile.identifier],
                       "the works to identify: the way back, then as the works wall the size switch and the inspector")
        XCTAssertTrue(coordinator.cachedItems[AtlasToolbarSlot.profile.identifier] === profile)
        XCTAssertEqual(toolbar.items.last?.itemIdentifier, AtlasToolbarSlot.profile.identifier)
    }

    func testProfileMenuWidthTracksAllMembersAndNotCurrentSelection() async throws {
        func width() -> CGFloat { AtlasChoiceMenuMetrics.profileWidth(names: model.perspectivePeople.map(\.displayName)) }
        let original = width(), toolbar = coordinator.toolbar
        let profileView = coordinator.cachedItems[AtlasToolbarSlot.profile.identifier]?.view
        for id in model.perspectivePeople.map(\.id) {
            model.choosePerspective(id); coordinator.update(scheme: .light)
            XCTAssertEqual(width(), original)
            XCTAssertTrue(coordinator.toolbar === toolbar)
            XCTAssertTrue(coordinator.cachedItems[AtlasToolbarSlot.profile.identifier]?.view === profileView)
        }
        let longName = "TEST · Alexandra Catherine Montgomery-Wellington · 自然观察成员"
        try await model.savePerson(PersonInput(displayName: longName, photographerCode: "LONG"), existing: nil)
        let person = try XCTUnwrap(model.perspectivePeople.first { $0.displayName == longName })
        XCTAssertEqual(width(), AtlasChoiceMenuMetrics.maximumProfileWidth)
        XCTAssertTrue(AtlasChoiceMenuMetrics.nameIsTruncated(longName, panelWidth: width()))
        model.choosePerspective(person.id); XCTAssertEqual(width(), AtlasChoiceMenuMetrics.maximumProfileWidth)
        try await model.savePerson(PersonInput(displayName: "TEST Al", photographerCode: "LONG"), existing: person)
        XCTAssertEqual(width(), original)
        let renamed = try XCTUnwrap(model.currentPerspectivePerson)
        try await model.savePerson(PersonInput(displayName: longName, photographerCode: "LONG", isActive: false), existing: renamed)
        XCTAssertEqual(width(), original); XCTAssertFalse(model.perspectivePeople.contains { $0.id == person.id })
        XCTAssertEqual(model.selectedPersonID, model.perspectivePeople.first?.id, "there is no joint view: the first member takes over")
    }

    func testCompactMenuUsesRenderedGlyphWidthsAndCapsLongNames() {
        let shortWide = String(repeating: "W", count: 12), shortNarrow = String(repeating: "i", count: 12)
        XCTAssertGreaterThan(AtlasChoiceMenuMetrics.profileWidth(names: [shortWide]), AtlasChoiceMenuMetrics.profileWidth(names: [shortNarrow]))
        let cjk = "陈华 · 自然观察者"
        let expected = min(320, max(180, ceil(AtlasChoiceMenuMetrics.textWidth(cjk) + AtlasChoiceMenuMetrics.profileChromeWidth)))
        XCTAssertEqual(AtlasChoiceMenuMetrics.profileWidth(names: [cjk]), expected)
        XCTAssertEqual(AtlasChoiceMenuMetrics.profileWidth(names: []), AtlasChoiceMenuMetrics.minimumProfileWidth)
        XCTAssertFalse(AtlasChoiceMenuMetrics.nameIsTruncated("联合图鉴", panelWidth: 180))
        // One row (the joint atlas) and the concentric inset above and below it.
        XCTAssertEqual(AtlasChoiceMenuMetrics.profileHeight(memberCount: 0), 40 + AtlasPopoverStyle.inset * 2)
        XCTAssertEqual(AtlasChoiceMenuMetrics.profileHeight(memberCount: 50), 400)
    }
    /// The inset grows with the width in whole points, one at a time, with no page-specific jumps; whole points so
    /// resizing the window changes it (and redraws the pages reading it) only once every 75 points.
    func testPageInsetsChangeContinuouslyWithoutPageSpecificBreakpoints() {
        var previous = AtlasPageMetrics.inset(for: 400)
        var steps = 0
        for width in stride(from: CGFloat(401), through: 2800, by: 1) {
            let inset = AtlasPageMetrics.inset(for: width)
            XCTAssertTrue((20...32).contains(inset))
            XCTAssertEqual(inset, inset.rounded())
            XCTAssertGreaterThanOrEqual(inset, previous)
            XCTAssertLessThanOrEqual(inset - previous, 1)
            if inset != previous { steps += 1 }
            previous = inset
        }
        XCTAssertEqual(steps, 12)
    }
    func testViewPreferencesStayIndependentAndRestoreWithoutChangingSelectionOrFilters() async throws {
        let browser = model.personalLifeDex
        let store = try await model.workspace.library()
        await browser.load(store: store, root: try XCTUnwrap(model.snapshot?.root), people: model.perspectivePeople)
        let selection = UUID(), photoA = UUID(), photoB = UUID()
        browser.update { $0.search = "Alcedo"; $0.sort = .number; $0.direction = .descending; $0.visibleCount = 120; $0.selectedID = selection; $0.scrollID = selection }
        let original = browser.state
        browser.binding(\.region).wrappedValue = "JP"
        var expected = original; expected.region = "JP"
        XCTAssertEqual(browser.state, expected)
        let first = try XCTUnwrap(browser.personID), person = try XCTUnwrap(model.perspectivePeople.first { $0.id != first })
        browser.personID = person.id
        browser.binding(\.region).wrappedValue = nil
        model.selection = .photos
        model.selectedPhotoID = photoA; model.selectedPhotoIDs = [photoA, photoB]
        model.selection = .inbox
        XCTAssertNil(browser.state.region)
        XCTAssertEqual(model.selectedPhotoIDs, [photoA, photoB]); XCTAssertEqual(model.selectedPhotoID, photoA)
        browser.personID = first
        XCTAssertEqual(browser.state, expected)
        let restarted = LifeDexBrowserModel()
        await restarted.load(store: store, root: try XCTUnwrap(model.snapshot?.root), people: model.perspectivePeople)
        restarted.personID = first
        XCTAssertEqual(restarted.state, expected.kept, "all but the search and where the list stood in it")
        XCTAssertEqual(restarted.state.region, "JP"); XCTAssertEqual(restarted.state.direction, .descending)
        restarted.personID = person.id
        XCTAssertNil(restarted.state.region)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "workspace.photoListMode"))
    }
    func testViewMenuMouseActivationClosesAfterTransferGraceButKeyboardCanStayOpen() async throws {
        let state = AtlasHoverMenuState(openDelay: .milliseconds(10), closeDelay: .milliseconds(25))
        state.triggerHover(true); state.activate(pinOnClick: false)
        XCTAssertTrue(state.isPresented); XCTAssertTrue(state.takesKeyboardFocus)
        state.triggerHover(false); state.panelHover(true)
        try await Task.sleep(for: .milliseconds(45))
        XCTAssertTrue(state.isPresented)
        state.panelHover(false)
        try await Task.sleep(for: .milliseconds(45))
        XCTAssertFalse(state.isPresented)
        state.openForKeyboard(); state.triggerHover(false); state.panelHover(false)
        try await Task.sleep(for: .milliseconds(45))
        XCTAssertTrue(state.isPresented)
        state.dismiss(); XCTAssertFalse(state.isPresented)
    }
}

@MainActor private struct ShellContentProbe: NSViewRepresentable {
    final class Record { weak var view: NSView?; var creationCount = 0 }
    let record: Record
    func makeNSView(context: Context) -> NSView {
        let view = NSView(); record.view = view; record.creationCount += 1; return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

@MainActor final class PhotoWallGeometryTests: XCTestCase {
    func testFixedDensityRowsUseOnlyThreeFiveSevenOrNineColumnsAndSharedInsets() {
        XCTAssertEqual(PhotoWallGeometry.allowedColumns, [3, 5, 7, 9])
        for width: CGFloat in [420, 680, 980, 1600, 2800] {
            let inset = AtlasPageMetrics.inset(for: width)
            for columns in PhotoWallGeometry.allowedColumns {
                let wall = PhotoWallGeometry(itemCount: 42, width: width, columns: columns, horizontalInset: inset)
                XCTAssertEqual(wall.columns, columns)
                XCTAssertEqual(wall.frames.count, 42)
                XCTAssertEqual(wall.rows.flatMap { Array($0.indices) }, Array(0..<42))
                for row in wall.rows {
                    XCTAssertEqual(row.frame.minX, inset, accuracy: 0.001)
                    XCTAssertLessThanOrEqual(row.frame.maxX, width - inset + 0.001)
                    if row.indices.count == columns { XCTAssertEqual(row.frame.maxX, width - inset, accuracy: 0.001) }
                    else { XCTAssertLessThan(row.frame.maxX, width - inset) }
                    for index in row.indices {
                        let frame = wall.frames[index]
                        XCTAssertEqual(frame.width, frame.height, accuracy: 0.001)
                        XCTAssertEqual(frame.minY, row.frame.minY, accuracy: 0.001)
                        XCTAssertEqual(frame.maxY, row.frame.maxY, accuracy: 0.001)
                        if index > row.indices.lowerBound {
                            XCTAssertEqual(frame.minX - wall.frames[index - 1].maxX, wall.spacing, accuracy: 0.001)
                        }
                    }
                }
                for index in wall.rows.indices.dropFirst() {
                    XCTAssertEqual(wall.rows[index].frame.minY - wall.rows[index - 1].frame.maxY, wall.spacing, accuracy: 0.001)
                }
            }
        }
    }

    func testPartialLastRowKeepsTheFullRowCellSizeAndEmptyWallHasNoFrames() {
        let wall = PhotoWallGeometry(itemCount: 7, width: 900, columns: 5, horizontalInset: 24)
        XCTAssertEqual(wall.rows.map { $0.indices.count }, [5, 2])
        XCTAssertTrue(wall.frames.allSatisfy { abs($0.width - wall.frames[0].width) < 0.001 })
        XCTAssertLessThan(wall.rows[1].frame.maxX, 876)
        let sparse = PhotoWallGeometry(itemCount: 1, width: 1800, columns: 5, horizontalInset: 32)
        XCTAssertEqual(sparse.frames[0].width * 5 + sparse.spacing * 4, 1736, accuracy: 0.001)
        let empty = PhotoWallGeometry(itemCount: 0, width: 980, columns: 5, horizontalInset: 24)
        XCTAssertTrue(empty.frames.isEmpty); XCTAssertTrue(empty.rows.isEmpty)
    }

    func testUnsupportedColumnCountsCannotCreateFourSixOrEightColumnLayouts() {
        for requested in -2...15 {
            let wall = PhotoWallGeometry(itemCount: 60, width: 980, columns: requested, horizontalInset: 24)
            XCTAssertTrue(PhotoWallGeometry.allowedColumns.contains(wall.columns))
            XCTAssertEqual(wall.rows[0].indices.count, wall.columns)
        }
        XCTAssertEqual(PhotoWallGeometry.validatedColumns(4), 3)
        XCTAssertEqual(PhotoWallGeometry.validatedColumns(6), 5)
        XCTAssertEqual(PhotoWallGeometry.validatedColumns(8), 7)
    }

    func testViewportQueriesReturnOnlyIntersectingFramesAndVerticalKeysUseNearestPhoto() {
        for columns in PhotoWallGeometry.allowedColumns {
            let wall = PhotoWallGeometry(itemCount: 300, width: 1200, columns: columns, horizontalInset: 28)
            let viewport = CGRect(x: 0, y: 800, width: 1200, height: 500)
            XCTAssertEqual(wall.indices(in: viewport), wall.frames.indices.filter { wall.frames[$0].intersects(viewport) })
            XCTAssertLessThan(wall.indices(in: viewport).count, wall.frames.count / 4)
            XCTAssertEqual(wall.indices(in: .null), [])
            XCTAssertEqual(wall.indices(in: CGRect(x: 0, y: wall.contentSize.height + 100, width: 1200, height: 100)), [])
            XCTAssertNil(wall.verticalNeighbor(from: 0, direction: -1))
            for row in wall.rows.dropLast() {
                for index in row.indices {
                    let neighbor = try! XCTUnwrap(wall.verticalNeighbor(from: index, direction: 1))
                    let targetRow = try! XCTUnwrap(wall.rows.first { $0.indices.contains(neighbor) })
                    XCTAssertGreaterThan(targetRow.frame.minY, row.frame.minY)
                    let distance = abs(wall.frames[neighbor].midX - wall.frames[index].midX)
                    XCTAssertTrue(targetRow.indices.allSatisfy { distance <= abs(wall.frames[$0].midX - wall.frames[index].midX) + 0.001 })
                }
            }
        }
    }

    func testNativeWallLayoutInvalidatesOnlyForChangedDensityOrDataAndProvidesRealItemSizes() {
        let layout = PhotoWallLayout()
        XCTAssertTrue(layout.configure(itemCount: 42, viewportWidth: 980, columns: 5, horizontalInset: 24))
        layout.prepare()
        let frames = layout.geometry.frames
        XCTAssertFalse(layout.configure(itemCount: 42, viewportWidth: 980, columns: 5, horizontalInset: 24))
        layout.prepare(); XCTAssertEqual(layout.geometry.frames, frames)
        for index in frames.indices {
            let path = IndexPath(item: index, section: 0)
            XCTAssertEqual(layout.layoutAttributesForItem(at: path)?.frame, frames[index])
            XCTAssertEqual(layout.itemSize(at: index), frames[index].size)
        }
        XCTAssertNil(layout.layoutAttributesForItem(at: IndexPath(item: 99, section: 0)))
        XCTAssertTrue(layout.configure(itemCount: 42, viewportWidth: 980, columns: 7, horizontalInset: 24))
        layout.prepare(); XCTAssertEqual(layout.geometry.columns, 7)
        XCTAssertNotEqual(layout.geometry.frames, frames)
    }

    func testTinyAndInvalidViewportDimensionsRemainFiniteWithoutOverflow() {
        for width: CGFloat in [1, 2, 20, 100, .nan, .infinity] {
            for columns in PhotoWallGeometry.allowedColumns {
                let wall = PhotoWallGeometry(itemCount: 20, width: width, columns: columns, horizontalInset: 32)
                for frame in wall.frames {
                    XCTAssertTrue(frame.width.isFinite && frame.height.isFinite)
                    XCTAssertGreaterThan(frame.width, 0); XCTAssertGreaterThan(frame.height, 0)
                    XCTAssertGreaterThanOrEqual(frame.minX, 0)
                    XCTAssertLessThanOrEqual(frame.maxX, wall.contentSize.width + 0.001)
                }
            }
        }
    }

    func testDensityHasExactlyFourStopsAndMagnificationMovesContinuouslyBetweenThem() {
        XCTAssertEqual(PhotoGridDensity.positions, 0.0...3.0)
        XCTAssertEqual((0...3).map { PhotoGridDensity.columns(for: Double($0)) }, [9, 7, 5, 3])
        for position in stride(from: -1.0, through: 4, by: 0.05) {
            XCTAssertTrue([3, 5, 7, 9].contains(PhotoGridDensity.columns(for: position)))
            XCTAssertTrue((0.0...3.0).contains(PhotoGridDensity.clamp(position)))
            XCTAssertEqual(PhotoGridDensity.snapped(position), PhotoGridDensity.snapped(position).rounded())
        }
        XCTAssertEqual(PhotoGridDensity.snapped(2.7), 3)
        XCTAssertEqual(PhotoGridDensity.snapped(2.2), 2)
        XCTAssertEqual(PhotoGridDensity.clamp(.nan), 2)
        for width: CGFloat in [560, 980, 1600, 2800] {
            let inset = AtlasPageMetrics.inset(for: width)
            let slightlyLarger = PhotoGridDensity.magnified(position: 2, amount: 0.001, width: width, inset: inset)
            let slightlySmaller = PhotoGridDensity.magnified(position: 2, amount: -0.001, width: width, inset: inset)
            XCTAssertGreaterThan(slightlyLarger, 2)
            XCTAssertLessThan(slightlyLarger, 2.1)
            XCTAssertLessThan(slightlySmaller, 2)
            XCTAssertGreaterThan(slightlySmaller, 1.9)
            XCTAssertEqual(PhotoGridDensity.magnified(position: 2, amount: 100, width: width, inset: inset), 3)
            XCTAssertEqual(PhotoGridDensity.magnified(position: 2, amount: -0.99, width: width, inset: inset), 0)
        }
    }

    func testGestureGeometryScalesActualCellsWithoutChangingRowsAndSettlesOnceToPackedDensity() {
        let packed = PhotoWallGeometry(itemCount: 42, width: 980, columns: 5, horizontalInset: 24)
        let side = packed.frames[0].width
        let transient = PhotoWallGeometry(itemCount: 42, width: 980, columns: 5, horizontalInset: 24, cellSide: side * 1.25, horizontalTranslation: -30)
        XCTAssertEqual(transient.columns, 5)
        XCTAssertEqual(transient.rows.map(\.indices), packed.rows.map(\.indices))
        XCTAssertEqual(transient.frames[0].minX, -6, accuracy: 0.001)
        for row in transient.rows {
            for index in row.indices {
                let frame = transient.frames[index]
                XCTAssertEqual(frame.width, side * 1.25, accuracy: 0.001)
                XCTAssertEqual(frame.height, frame.width, accuracy: 0.001)
                XCTAssertEqual(frame.minY, row.frame.minY, accuracy: 0.001)
                if index > row.indices.lowerBound { XCTAssertEqual(frame.minX - transient.frames[index - 1].maxX, transient.spacing, accuracy: 0.001) }
            }
        }
        for index in transient.rows.indices.dropFirst() {
            XCTAssertEqual(transient.rows[index].frame.minY - transient.rows[index - 1].frame.maxY, transient.spacing, accuracy: 0.001)
        }
        let next = PhotoWallGeometry(itemCount: 42, width: 980, columns: 5, horizontalInset: 24, cellSide: side * 1.25 + 0.01, horizontalTranslation: -30)
        XCTAssertEqual(next.frames[0].width - transient.frames[0].width, 0.01, accuracy: 0.0001)
        let rect = CGRect(x: 0, y: 500, width: 980, height: 600)
        XCTAssertEqual(transient.indices(in: rect), transient.frames.indices.filter { transient.frames[$0].intersects(rect) })
        let layout = PhotoWallLayout()
        layout.configure(itemCount: 42, viewportWidth: 980, columns: 5, horizontalInset: 24); layout.prepare()
        layout.presentGesture(transient); layout.prepare()
        XCTAssertTrue(layout.isPresentingGesture)
        XCTAssertEqual(layout.geometry.frames, transient.frames)
        XCTAssertTrue(layout.configure(itemCount: 42, viewportWidth: 980, columns: 5, horizontalInset: 24))
        layout.prepare()
        XCTAssertFalse(layout.isPresentingGesture)
        XCTAssertEqual(layout.geometry.frames, packed.frames)
        XCTAssertFalse(layout.configure(itemCount: 42, viewportWidth: 980, columns: 5, horizontalInset: 24))
    }

    func testDensitySettlementPreservesExactEndpointsMovingSquaresVisibleQueriesAndPhotoAnchor() {
        let source = PhotoWallGeometry(itemCount: 180, width: 1200, columns: 9, horizontalInset: 28)
        let target = PhotoWallGeometry(itemCount: 180, width: 1200, columns: 3, horizontalInset: 28)
        let start = PhotoWallGeometry.transition(from: source, to: target, progress: 0)
        let finish = PhotoWallGeometry.transition(from: source, to: target, progress: 1)
        XCTAssertEqual(start.frames, source.frames); XCTAssertEqual(start.columns, 9)
        XCTAssertEqual(start.contentSize, source.contentSize)
        XCTAssertEqual(finish.frames, target.frames); XCTAssertEqual(finish.columns, 3)
        XCTAssertEqual(finish.contentSize, target.contentSize)
        let anchorIndex = 43, originalFrame = source.frames[43]
        let originalPoint = CGPoint(x: originalFrame.minX + originalFrame.width * 0.3, y: originalFrame.minY + originalFrame.height * 0.45)
        let viewport = CGRect(x: 0, y: 400, width: 1200, height: 500)
        let anchor = PhotoGridZoomAnchor(id: UUID(), item: originalFrame, point: originalPoint, viewport: viewport)
        for progress: CGFloat in [0.05, 0.25, 0.5, 0.75, 0.95] {
            let wall = PhotoWallGeometry.transition(from: source, to: target, progress: progress)
            XCTAssertEqual(wall.frames.count, 180)
            XCTAssertEqual(wall.columns, 9, "Intermediate frames retain source row identity until the exact endpoint")
            for frame in wall.frames {
                XCTAssertEqual(frame.width, frame.height, accuracy: 0.001)
                XCTAssertEqual(frame.width, wall.frames[0].width, accuracy: 0.001)
                XCTAssertGreaterThan(frame.width, 0)
            }
            for fraction: CGFloat in [0, 0.2, 0.5, 0.9] {
                let y = fraction * max(0, wall.contentSize.height - 500)
                for rect in [CGRect(x: 0, y: y, width: 1200, height: 500), CGRect(x: 200, y: y, width: 430, height: 260), CGRect(x: 1000, y: y, width: 250, height: 380)] {
                    XCTAssertEqual(wall.indices(in: rect), wall.frames.indices.filter { wall.frames[$0].intersects(rect) }, "Moving photos must not disappear from partial-viewport queries")
                }
            }
            let current = wall.frames[anchorIndex]
            let origin = anchor.origin(for: current, viewportHeight: viewport.height, contentHeight: wall.contentSize.height)
            XCTAssertEqual(current.minY + current.height * anchor.fraction - origin, anchor.viewportY, accuracy: 0.001)
        }
        let shorter = PhotoWallGeometry(itemCount: 7, width: 1200, columns: 3, horizontalInset: 28)
        let replaced = PhotoWallGeometry.transition(from: source, to: shorter, progress: 0.4)
        XCTAssertEqual(replaced.frames, shorter.frames, "Changed photo identity/count cannot be interpolated against an obsolete source")
        XCTAssertEqual(replaced.contentSize, shorter.contentSize)
    }

    func testThumbnailResolutionIsBucketedDuringLayoutChanges() {
        XCTAssertEqual(PhotoThumbnailResolution.bucket(for: 300), 640)
        XCTAssertEqual(PhotoThumbnailResolution.bucket(for: 640), 640)
        XCTAssertEqual(PhotoThumbnailResolution.bucket(for: 641), 1024)
        XCTAssertEqual(PhotoThumbnailResolution.bucket(for: 1600), 2400)
        XCTAssertEqual(PhotoThumbnailResolution.bucket(for: 50_000), 2400)
        XCTAssertEqual(Set((100...600).map(PhotoThumbnailResolution.bucket)).count, 1)
    }

    func testLargeWallGeometryAndVisibleQueriesStayBounded() {
        let started = Date.timeIntervalSinceReferenceDate
        let wall = PhotoWallGeometry(itemCount: 50_000, width: 1600, columns: 9, horizontalInset: 32)
        let layoutDuration = Date.timeIntervalSinceReferenceDate - started
        XCTAssertEqual(wall.frames.count, 50_000)
        var largestVisible = 0
        let queryStarted = Date.timeIntervalSinceReferenceDate
        for step in 0..<1000 {
            let y = CGFloat(step) / 1000 * max(0, wall.contentSize.height - 900)
            largestVisible = max(largestVisible, wall.indices(in: CGRect(x: 0, y: y, width: 1600, height: 900)).count)
        }
        let queryDuration = Date.timeIntervalSinceReferenceDate - queryStarted
        XCTAssertLessThan(largestVisible, 80)
        XCTAssertLessThan(layoutDuration, 5)
        XCTAssertLessThan(queryDuration, 5)
        let target = PhotoWallGeometry(itemCount: 50_000, width: 1600, columns: 3, horizontalInset: 32)
        let transitionStarted = Date.timeIntervalSinceReferenceDate
        let intermediate = PhotoWallGeometry.transition(from: wall, to: target, progress: 0.5)
        let transitionDuration = Date.timeIntervalSinceReferenceDate - transitionStarted
        XCTAssertEqual(intermediate.frames.count, 50_000)
        XCTAssertLessThan(transitionDuration, 5)
        print("PhotoWall 50,000 geometry: \(layoutDuration)s; 1,000 visible queries: \(queryDuration)s; one settlement geometry frame: \(transitionDuration)s; max visible: \(largestVisible)")
    }
}
