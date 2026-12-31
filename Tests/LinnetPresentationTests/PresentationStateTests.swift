import AppKit
import SwiftUI
import XCTest
import LinnetCore

@MainActor final class PresentationStateTests: XCTestCase {
    private var model: AppModel!
    private var root: URL!

    override func setUp() async throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        root = TestFolder.url.appendingPathComponent("Linnet-Presentation-\(UUID().uuidString)")
        let sample = project.appendingPathComponent("LocalLibraries/SampleBackup")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("Requires a sample library that is not in this repository.") }
        let backup = try LibraryBackup.inspect(at: sample)
        guard backup.readyPhotos == 8 else { throw XCTSkip("Requires the explicit TEST FIXTURE backup.") }
        _ = try LibraryBackup.restore(backup, to: root)
        model = AppModel()
        await model.activate(root, mode: .existing)
        XCTAssertNotNil(model.snapshot)
    }

    override func tearDown() async throws {
        guard model != nil else { return }
        let store = try await model.workspace.library()
        try await store.close()
        model = nil
    }

    func testNativeWallMagnificationUsesOneNearestDensitySettleAndPreservesSelection() throws {
        var size = 2.0, anchor: UUID?, cleared = false
        let ids = Set(model.photoLibrary.prefix(2).map(\.id))
        let grid = NativePhotoGrid(photos: model.photoLibrary, zoomPosition: Binding(get: { size }, set: { size = $0 }), selectedIDs: ids, focusedID: model.photoLibrary.first?.id,
            isActive: { true }, anchorID: Binding(get: { anchor }, set: { anchor = $0 }),
            content: { _, size in AnyView(Color.clear.frame(width: size.width, height: size.height)) }, keyAction: { _,_,_,_ in false },
            selectionAction: { values, _ in cleared = values.isEmpty })
        let coordinator = grid.makeCoordinator(), collection = NativePhotoGrid.CollectionView(), scroll = NSScrollView()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { coordinator.zoomWork?.cancel(); coordinator.active = false; window.close() }
        let layout = PhotoWallLayout()
        collection.collectionViewLayout = layout; collection.horizontalInset = 24
        collection.frame = CGRect(x: 0, y: 0, width: 900, height: 1800)
        collection.register(NativePhotoGrid.Item.self, forItemWithIdentifier: NSUserInterfaceItemIdentifier("photo"))
        coordinator.photos = model.photoLibrary
        coordinator.indexByID = Dictionary(uniqueKeysWithValues: model.photoLibrary.enumerated().map { ($0.element.id, $0.offset) })
        coordinator.collection = collection; coordinator.scroll = scroll
        collection.itemCount = model.photoLibrary.count
        collection.zoomPosition = size
        collection.dataSource = coordinator; scroll.documentView = collection; window.contentView = scroll
        collection.updateMetrics(width: scroll.contentSize.width); collection.reloadData()
        scroll.layoutSubtreeIfNeeded(); collection.layoutSubtreeIfNeeded()
        let first = try XCTUnwrap(layout.geometry.frames.first)
        let center = CGPoint(x: first.midX, y: first.midY)
        let increased = PhotoGridDensity.magnified(position: 2, amount: 0.25, width: scroll.contentSize.width, inset: 24)
        let expected = PhotoGridDensity.magnified(position: increased, amount: -0.10, width: scroll.contentSize.width, inset: 24)
        coordinator.magnify(0.25, at: center)
        coordinator.magnify(-0.10, at: center)
        coordinator.flushMagnification()
        XCTAssertEqual(size, expected, accuracy: 0.001)
        XCTAssertEqual(collection.zoomPosition, size, accuracy: 0.001)
        XCTAssertTrue(collection.isMagnifying)
        coordinator.finishMagnifying(at: center)
        XCTAssertFalse(collection.isMagnifying)
        XCTAssertEqual(size, PhotoGridDensity.snapped(expected), accuracy: 0.001)
        XCTAssertEqual(layout.geometry.columns, PhotoGridDensity.columns(for: size))
        XCTAssertFalse(layout.isPresentingGesture)
        let settled = layout.geometry.frames
        let settledOrigin = scroll.contentView.bounds.origin
        coordinator.finishMagnifying(at: center)
        XCTAssertEqual(layout.geometry.frames, settled, "Repeated end events must not cause a second settle")
        XCTAssertEqual(scroll.contentView.bounds.origin, settledOrigin)
        collection.mode = .square
        collection.updateMetrics(width: scroll.contentSize.width)
        XCTAssertEqual(layout.geometry.frames, settled, "Fit and crop modes must use identical cell positions and density")
        XCTAssertEqual(coordinator.parent.selectedIDs, ids)
        XCTAssertEqual(coordinator.photos.map(\.id), model.photoLibrary.map(\.id))
        XCTAssertFalse(cleared)
        XCTAssertTrue(collection.gestureRecognizers.isEmpty, "The discontinued custom marquee must not compete with photo and scroll gestures")
        collection.blankAction = { cleared = true }
        let point = collection.convert(CGPoint(x: 4, y: first.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        collection.mouseDown(with: event)
        XCTAssertTrue(cleared, "Clicking the true blank margin must still clear selection")
    }

    func testEscapeSelectionResetStartsANewRangeAndIgnoresUnknownIDs() {
        let ids = model.photoLibrary.map(\.id)
        XCTAssertGreaterThanOrEqual(ids.count, 3, "one member's photos")
        model.selectPhoto(ids[0], extending: false, range: false)
        model.clearPhotoSelection()
        model.selectPhoto(ids[2], extending: false, range: true)
        XCTAssertEqual(model.selectedPhotoIDs, [ids[2]])
        model.selectPhoto(UUID(), extending: false, range: false)
        XCTAssertEqual(model.selectedPhotoIDs, [ids[2]])
    }
    func testSelectAllUsesEntireFilteredResultWithoutLoadingEveryCell() async throws {
        model.selection = .photos
        model.clearPhotoFilters(); await model.reloadPhotoLibrary()
        let all = model.photoLibrary.map(\.id)
        model.photoLibrary = Array(model.photoLibrary.prefix(1)); model.hasMorePhotos = true
        await model.selectAllFilteredPhotos()
        XCTAssertEqual(model.selectedPhotoIDs, Set(all))
        XCTAssertEqual(model.photoLibrary.count, 1, "Selecting all must not load every photo cell")
        await model.reloadPhotoLibrary(loadMore: true)
        XCTAssertEqual(model.selectedPhotoIDs, Set(all))
        model.photoFilter.search = model.photoLibrary.first!.fields.originalFilename
        await model.reloadPhotoLibrary(); await model.selectAllFilteredPhotos()
        XCTAssertEqual(model.selectedPhotoIDs, Set(model.photoLibrary.map(\.id)))
        XCTAssertLessThan(model.selectedPhotoIDs.count, all.count)
    }
    func testZoomAnchorPreservesPhotoFractionAndClampsToScrollableBounds() {
        let anchor = PhotoGridZoomAnchor(id: UUID(), item: CGRect(x: 0, y: 500, width: 200, height: 150), point: CGPoint(x: 100, y: 560), viewport: CGRect(x: 0, y: 400, width: 800, height: 600))
        let newItem = CGRect(x: 0, y: 800, width: 300, height: 225)
        let offset = anchor.origin(for: newItem, viewportHeight: 600, contentHeight: 3000)
        XCTAssertEqual(newItem.minY + newItem.height * 0.4 - offset, 160, accuracy: 0.01)
        XCTAssertEqual(anchor.origin(for: CGRect(x: 0, y: 0, width: 100, height: 100), viewportHeight: 600, contentHeight: 3000), 0)
        XCTAssertEqual(anchor.origin(for: CGRect(x: 0, y: 2900, width: 100, height: 100), viewportHeight: 600, contentHeight: 3000), 2400)
        XCTAssertEqual(anchor.origin(for: newItem, viewportHeight: 1000, contentHeight: 800), 0)
    }

    func testShiftSelectionCanGrowAndShrinkWithoutOpeningInspector() {
        model.isInspectorPresented = false
        let ids = model.photoLibrary.map(\.id)
        XCTAssertGreaterThanOrEqual(ids.count, 3, "one member's photos")
        model.selectPhoto(ids[0], extending: false, range: false)
        model.selectPhoto(ids[2], extending: false, range: true)
        XCTAssertEqual(model.selectedPhotoIDs, Set(ids[0...2]))
        model.selectPhoto(ids[1], extending: false, range: true)
        XCTAssertEqual(model.selectedPhotoIDs, Set(ids[0...1]))
        model.selectPhoto(ids[1], extending: true, range: false)
        XCTAssertEqual(model.selectedPhotoIDs, [ids[0]])
        XCTAssertTrue(model.selectedPhotoIDs.contains(model.selectedPhotoID!))
        XCTAssertFalse(model.isInspectorPresented)
    }

    func testInspectorPreferenceIsPerContextAndOverviewDoesNotConsumeWidth() {
        let defaults = UserDefaults.standard
        let keys = ["workspace.inspector.photos.chosen", "workspace.inspector.species", "workspace.inspector.species.manual"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) } } }
        keys.forEach { defaults.removeObject(forKey: $0) }
        model.selection = .photos; model.isInspectorPresented = true
        model.selection = .dashboard
        XCTAssertFalse(model.isInspectorPresented); XCTAssertFalse(model.supportsInspector)
        model.selection = .statistics
        XCTAssertFalse(model.isInspectorPresented); XCTAssertFalse(model.supportsInspector)
        model.selection = .photos
        XCTAssertTrue(model.isInspectorPresented)
        model.selection = .species
        XCTAssertFalse(model.isInspectorPresented)
    }

    func testRailNavigationLeavesImmersionAndPreservesPageContext() throws {
        let photo = try XCTUnwrap(model.photoLibrary.first?.id)
        let taxon = UUID()
        model.selection = .photos
        model.selectedPhotoID = photo; model.selectedPhotoIDs = [photo]
        model.photoScrollAnchorID = photo; model.photoFilter.search = "TEST"
        model.speciesNavigation = [taxon]
        model.photoBrowserID = photo; model.isPhotoImmersive = true

        model.navigate(to: .species)
        XCTAssertEqual(model.selection, .species)
        XCTAssertFalse(model.isPhotoImmersive); XCTAssertNil(model.photoBrowserID)
        XCTAssertEqual(model.speciesNavigation, [taxon])
        XCTAssertEqual(model.selectedPhotoIDs, [photo]); XCTAssertEqual(model.photoScrollAnchorID, photo)
        XCTAssertEqual(model.photoFilter.search, "TEST")
    }

    func testRailNavigationKeepsCurrentInspectorAndRespectsOpenMaintenance() {
        model.selection = .photos; model.isInspectorPresented = true
        model.navigate(to: .photos)
        XCTAssertTrue(model.isInspectorPresented)
        model.isMaintenancePresented = true
        model.navigate(to: .dashboard)
        XCTAssertEqual(model.selection, .photos)
    }

    func testLibrarySwitchWaitsForImportPlanningThenRefreshesTheWorkspace() async throws {
        let oldID = try XCTUnwrap(model.snapshot?.manifest.libraryID)
        let oldPhotos = model.photoLibrary.map(\.id), oldPerson = try XCTUnwrap(model.selectedPersonID)
        let target = TestFolder.url.appendingPathComponent("Linnet-Switch-\(UUID().uuidString)")
        let candidate = try await LibraryStore.open(root: target, mode: .create)
        let targetID = try await candidate.snapshot().manifest.libraryID
        _ = try await candidate.savePerson(PersonInput(displayName: "TEST", photographerCode: "T"))
        try await candidate.close()
        model.selectedPhotoID = oldPhotos.first; model.selectedPhotoIDs = Set(oldPhotos.prefix(2))
        model.isPlanningCSV = true
        XCTAssertFalse(model.canChooseLibrary)
        await model.activate(target, mode: .existing)
        XCTAssertEqual(model.snapshot?.manifest.libraryID, oldID)
        XCTAssertEqual(model.photoLibrary.map(\.id), oldPhotos)

        model.isPlanningCSV = false; model.photoBrowserID = oldPhotos.first
        XCTAssertTrue(model.canChooseLibrary, "a photo open large is closed with its library, and holds nothing up")
        await model.activate(target, mode: .existing)
        XCTAssertEqual(model.snapshot?.manifest.libraryID, targetID); XCTAssertFalse(model.isViewingPhoto)
        XCTAssertEqual(model.libraryDisplayName, target.lastPathComponent)
        XCTAssertTrue(model.photoLibrary.isEmpty)
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)
        XCTAssertNil(model.selectedPhotoID)
        let original = try await LibraryStore.open(root: root, mode: .existing)
        var mine = PhotoBrowseFilter(); mine.personID = oldPerson
        let originalPhotos = try await original.browsePhotos(mine, limit: 200).photos
        XCTAssertEqual(Set(originalPhotos.map(\.id)), Set(oldPhotos))
        try await original.close()
    }

    func testFailedLibrarySwitchKeepsCurrentConnectionAndPhotoSelection() async throws {
        let oldID = try XCTUnwrap(model.snapshot?.manifest.libraryID)
        let photoID = try XCTUnwrap(model.photoLibrary.first?.id)
        model.selectedPhotoID = photoID; model.selectedPhotoIDs = [photoID]
        let missing = root.appendingPathComponent("missing-library")
        await model.activate(missing, mode: .existing)
        XCTAssertEqual(model.snapshot?.manifest.libraryID, oldID)
        XCTAssertEqual(model.selectedPhotoID, photoID)
        XCTAssertEqual(model.selectedPhotoIDs, [photoID])
        let detail = try await model.workspace.library().photoDetail(id: photoID)
        XCTAssertEqual(detail.photo.id, photoID)
    }

    /// On 照片 it comes with the photo chosen and goes with it, over the wall and never beside it; its button
    /// keeps it away, and rests while nothing is chosen.
    func testInspectorComesAndGoesWithThePhotoChosen() throws {
        model.selection = .photos
        let defaults = UserDefaults.standard, key = model.inspectorPreferenceKey, saved = defaults.object(forKey: key)
        defer { if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) } }
        defaults.removeObject(forKey: key); model.selection = .dashboard; model.selection = .photos; model.clearPhotoSelection()
        XCTAssertFalse(model.showsInspector); XCTAssertFalse(model.canToggleInspector)
        let photos = Array(model.photoLibrary.prefix(2)); XCTAssertEqual(photos.count, 2)
        model.selectPhoto(photos[0].id, extending: false, range: false)
        XCTAssertTrue(model.showsInspector); XCTAssertFalse(model.docksInspector); XCTAssertTrue(model.canToggleInspector)
        model.clearPhotoSelection(); XCTAssertFalse(model.showsInspector)
        // The button does nothing with nothing chosen.
        model.toggleInspector(); XCTAssertFalse(model.showsInspector); XCTAssertTrue(model.isInspectorPresented)
        // Closed by hand it stays away from the next photos too, and on coming back to the page, until its button is used again.
        model.selectPhoto(photos[0].id, extending: false, range: false); model.toggleInspector()
        for photo in photos { model.selectPhoto(photo.id, extending: false, range: false); XCTAssertFalse(model.showsInspector) }
        model.navigate(to: .dashboard); model.navigate(to: .photos); XCTAssertFalse(model.showsInspector)
        model.toggleInspector(); XCTAssertTrue(model.showsInspector)
    }

    func testFilteringBatchSelectionKeepsAnAvailablePhotoInInspector() async throws {
        let photos = Array(model.photoLibrary.prefix(3))
        XCTAssertEqual(photos.count, 3)
        model.selection = .photos; model.isInspectorPresented = true
        model.selectedPhotoIDs = Set(photos.map(\.id)); model.selectedPhotoID = photos[2].id
        model.photoFilter.search = photos[0].fields.originalFilename
        await model.reloadPhotoLibrary()
        XCTAssertEqual(model.selectedPhotoIDs, [photos[0].id])
        XCTAssertEqual(model.selectedPhotoID, photos[0].id)
        XCTAssertTrue(model.showsInspector)
        model.photoFilter.search = "NO SUCH SAMPLE PHOTO"
        await model.reloadPhotoLibrary()
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty)
        XCTAssertNil(model.selectedPhotoID)
        XCTAssertFalse(model.showsInspector, "it goes with the photo")
    }

    func testQuickBatchAssociationUndoRestoresBothPhotos() async throws {
        // Two of the selected member's own photos (there is no joint view showing everyone's) and a species new to both.
        let store = try await model.workspace.library()
        let ids = Set(model.photoLibrary.filter { $0.fields.mediaRole == .personal }.prefix(2).map(\.id))
        XCTAssertEqual(ids.count, 2)
        var before: [UUID: Set<UUID>] = [:]
        for id in ids { before[id] = Set(try await store.photoDetail(id: id).taxa.map(\.taxon.id)) }
        var fields = TaxonFields(scientificName: "Undo Fixture species"); fields.status = .accepted
        let taxon = try await store.saveTaxon(fields)
        model.selectedPhotoIDs = ids
        let manager = UndoManager()
        try await model.associateSelectedPhotos(taxonID: taxon.id, status: .candidate, undoManager: manager)
        for id in ids { let detail = try await store.photoDetail(id: id); XCTAssertEqual(detail.taxa.map(\.taxon.id), [taxon.id], "in place of what it was, not beside it") }
        if manager.groupingLevel > 0 { manager.endUndoGrouping() }
        XCTAssertTrue(manager.canUndo); manager.undo()
        try await waitForFeedback("已撤销物种指定")
        for id in ids { let detail = try await store.photoDetail(id: id); XCTAssertEqual(Set(detail.taxa.map(\.taxon.id)), before[id]) }
        XCTAssertEqual(model.selectedPhotoIDs, ids)
        // A photo with several birds: the second joins the first, and choosing one of them makes it the only one.
        let one = try XCTUnwrap(ids.first { before[$0]?.isEmpty == false } ?? ids.first), first = try await store.saveTaxon(TaxonFields(scientificName: "Undo Fixture first"))
        try await model.associateSelectedPhotos(taxonID: first.id, status: .confirmed, undoManager: nil, ids: [one])
        try await model.associateSelectedPhotos(taxonID: taxon.id, status: .confirmed, keepingOthers: true, undoManager: nil, ids: [one])
        var now = Set(try await store.photoDetail(id: one).taxa.map(\.taxon.id)); XCTAssertEqual(now, [first.id, taxon.id])
        try await model.associateSelectedPhotos(taxonID: first.id, status: .confirmed, undoManager: nil, ids: [one])
        now = Set(try await store.photoDetail(id: one).taxa.map(\.taxon.id)); XCTAssertEqual(now, [first.id])
    }

    func testUndoRefusesToOverwriteSubsequentPhotoChanges() async throws {
        let id = UUID(uuidString: "014ED25C-E34A-4187-84B8-0DA4DAAB5A8F")!
        model.selectedPhotoIDs = [id]
        let manager = UndoManager()
        try await model.associateSelectedPhotos(taxonID: UUID(uuidString: "D4E0B0B0-8E98-48AD-9766-8DEA5BADF449")!, status: .candidate, undoManager: manager)
        var edit = PhotoEdit(); edit.featured = .set(true)
        await model.quickPhotoEdit(edit, ids: [id])
        if manager.groupingLevel > 0 { manager.endUndoGrouping() }
        manager.undo()
        for _ in 0..<100 { if model.photoError != nil { break }; try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(model.photoError)
        let detail = try await model.workspace.library().photoDetail(id: id)
        XCTAssertTrue(detail.photo.fields.isFeatured); XCTAssertEqual(detail.taxa.count, 1)
    }

    func testClassificationAndUnphotographedFiltersCoverLaterPages() async throws {
        let store = try await model.workspace.library(), member = try XCTUnwrap(model.selectedPersonID)
        var targetID: UUID?
        for index in 0..<520 {
            var fields = TaxonFields(scientificName: String(format: "ZZZ UI Fixture %04d", index))
            fields.lineage.family = index == 519 ? "UX Target Family" : "UX Other Family"
            let taxon = try await store.saveTaxon(fields)
            // The species list is always one member's; each taxon is observed by them so it is listed.
            var observation = ObservationFields(observedOn: "2020-01-01"); observation.taxonID = taxon.id; observation.identificationStatus = .confirmed
            _ = try await store.createObservation(observation, observerIDs: [member])
            if index == 519 { targetID = taxon.id }
        }
        await model.reloadSpecies()
        XCTAssertEqual(model.species.count, 200)
        XCTAssertFalse(model.species.contains { $0.id == targetID })
        model.speciesClassificationSearch = "UX Target Family"
        model.speciesPhotoScope = .unphotographed
        await model.reloadSpecies()
        XCTAssertEqual(model.speciesTotal, 1)
        XCTAssertEqual(model.species.first?.id, targetID)
    }

    func testImportResultCollectionRemainsScopedWhenSearching() async throws {
        let all = model.photoTotal, targets = Array(model.photoLibrary.prefix(2))
        XCTAssertEqual(targets.count, 2)
        model.photoImportPaths = Set(targets.map { $0.fields.relativePath })
        await model.reloadPhotoLibrary()
        XCTAssertEqual(model.photoTotal, 2)
        let name = targets[1].fields.originalFilename
        model.photoFilter.search = (name as NSString).deletingPathExtension
        await model.reloadPhotoLibrary()
        XCTAssertEqual(model.photoTotal, 1)
        XCTAssertEqual(model.photoLibrary.first?.fields.originalFilename, name)
        model.photoImportPaths = nil; model.photoFilter = PhotoBrowseFilter()
        await model.reloadPhotoLibrary()
        XCTAssertEqual(model.photoTotal, all)
    }

    /// An outing's finished photos stand alone on the wall, under what they are, until they are cleared or the page is left.
    func testAnOutingsPhotosAreShownAloneForThisOnce() async throws {
        let all = model.photoTotal, some = model.photoLibrary.prefix(2).map(\.id); XCTAssertGreaterThan(all, some.count)
        model.navigate(to: .photos); model.photoBrowserID = some[0]; model.navigate(to: .outings)
        await model.showPhotos(Set(some), title: "2026年12月2日 · TEST")
        XCTAssertEqual(model.selection, .photos); XCTAssertFalse(model.isViewingPhoto, "the photo left open there does not lie over them")
        XCTAssertEqual(model.photoLibrary.map(\.id), some, "in the wall's own order"); XCTAssertEqual(model.photoTotal, 2); XCTAssertEqual(model.photoPathsTitle, "2026年12月2日 · TEST")
        model.clearPhotoFilters(); XCTAssertNil(model.photoPathsTitle)
        for _ in 0..<200 where model.photoTotal != all { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.photoTotal, all, "read again by itself")
        await model.showPhotos(Set(some), title: "2026年12月2日 · TEST"); XCTAssertEqual(model.photoTotal, 2)
        model.navigate(to: .statistics); XCTAssertNil(model.photoImportPaths)
        for _ in 0..<200 where model.photoTotal != all { try await Task.sleep(for: .milliseconds(20)) }
        model.navigate(to: .photos); XCTAssertEqual(model.photoTotal, all); XCTAssertNil(model.photoPathsTitle)
    }

    /// A species' page sends the name it shows, which the library's own records may not hold: the species counts, not the name.
    func testOneSpeciesPhotosAreFoundWhateverItIsCalled() async throws {
        let store = try await model.workspace.library(), photo = try XCTUnwrap(model.photoLibrary.first?.id)
        let taxon = try await store.saveTaxon(TaxonFields(scientificName: "Name Fixture species"))
        try await model.associateSelectedPhotos(taxonID: taxon.id, status: .confirmed, undoManager: nil, ids: [photo])
        model.photoFilter.search = "トビ"; model.photoOnlySpecies = taxon.id; await model.reloadPhotoLibrary()
        XCTAssertEqual(model.photoLibrary.map(\.id), [photo]); XCTAssertEqual(model.photoDays?.values.reduce(0, +), 1)
    }

    func testPersonPerspectiveExcludesExternalReferencePhotos() async throws {
        let person = try XCTUnwrap(model.snapshot?.people.first { $0.displayName.contains("人物 A") })
        model.selectedPersonID = person.id
        await model.reloadPhotoLibrary()
        XCTAssertEqual(model.photoTotal, 3)
        XCTAssertTrue(model.photoLibrary.allSatisfy { $0.fields.mediaRole == .personal && $0.fields.photographerPersonID == person.id })
    }

    func testBatchObservationAssociationUndoAndSelectionRetention() async throws {
        let ids = Set(model.photoLibrary.filter { ["TEST_FIXTURE_3.jpg", "TEST_FIXTURE_4.jpg"].contains($0.fields.originalFilename) }.map(\.id))
        let entries = try await model.workspace.library().observationJournal().entries
        let observation = try XCTUnwrap(entries.first?.id)
        model.selectedPhotoIDs = ids
        model.photoScrollAnchorID = ids.sorted { $0.uuidString < $1.uuidString }.last
        let scrollAnchor = model.photoScrollAnchorID
        let manager = UndoManager()
        try await model.associateSelectedPhotos(observationID: observation, undoManager: manager)
        let store = try await model.workspace.library()
        for id in ids { let detail = try await store.photoDetail(id: id); XCTAssertTrue(detail.observations.contains { $0.observation.id == observation }) }
        XCTAssertEqual(model.selectedPhotoIDs, ids)
        XCTAssertEqual(model.photoScrollAnchorID, scrollAnchor)
        if manager.groupingLevel > 0 { manager.endUndoGrouping() }; manager.undo()
        try await waitForFeedback("已撤销观察记录的关联")
        for id in ids { let detail = try await store.photoDetail(id: id); XCTAssertFalse(detail.observations.contains { $0.observation.id == observation }) }
    }

    func testExternalReferenceCannotEnterBatchObservationEvidence() async throws {
        // A personal photo with no observation yet (the wall is newest first, so the first one may already have some).
        var unlinked: Photo?
        for photo in model.photoLibrary where photo.fields.mediaRole == .personal {
            if try await model.workspace.library().photoDetail(id: photo.id).observations.isEmpty { unlinked = photo; break }
        }
        let personal = try XCTUnwrap(unlinked)
        // External references belong to no member, so they are read from the library rather than a member's photo wall.
        let everything = try await model.workspace.library().browsePhotos(PhotoBrowseFilter(), limit: 200).photos
        let reference = try XCTUnwrap(everything.first { $0.fields.mediaRole == .externalReference })
        model.selectedPhotoIDs = [personal.id, reference.id]
        let entries = try await model.workspace.library().observationJournal().entries
        let observation = try XCTUnwrap(entries.first?.id)
        do {
            try await model.associateSelectedPhotos(observationID: observation, undoManager: nil)
            XCTFail("External reference must not become personal evidence.")
        } catch { }
        let detail = try await model.workspace.library().photoDetail(id: personal.id)
        XCTAssertTrue(detail.observations.isEmpty)
    }

    func testRemovedPhotoLeavesLibraryAndItsRestoreButtonWorks() async throws {
        let photo = try XCTUnwrap(model.photoLibrary.first { $0.fields.mediaRole == .personal })
        let total = model.photoTotal
        let detail = try await model.workspace.library().photoDetail(id: photo.id)
        try await model.removePhotos(PhotoEditorSelection(details: [detail]), reason: "TEST")
        XCTAssertEqual(model.photoTotal, total - 1); XCTAssertFalse(model.photoLibrary.contains { $0.id == photo.id })

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ArchiveRecoveryView().environmentObject(model))
        window.orderBack(nil); defer { window.close() }
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(50)); window.contentView?.layoutSubtreeIfNeeded(); window.contentView?.displayIfNeeded() }
        // The restore button sits at the right edge of the first row: under the title, the kinds' switch and the month's heading.
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 612, y: 520 - 190), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            try await Task.sleep(for: .milliseconds(60))
        }
        for _ in 0..<40 where model.photoTotal != total { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.photoTotal, total)
        let remaining = try await model.workspace.library().removedPhotos(); XCTAssertTrue(remaining.isEmpty)
    }

    func testInboxSelectionAndScrollStayIndependentFromGallery() async throws {
        let galleryID = try XCTUnwrap(model.photoLibrary.first?.id)
        model.selection = .photos
        model.selectPhoto(galleryID, extending: false, range: false)
        model.photoScrollAnchorID = galleryID
        let filter = model.photoFilter
        await model.openInbox()
        let ids = model.inboxPhotos.map(\.id)
        XCTAssertFalse(ids.isEmpty)
        model.selectPhoto(ids[0], extending: false, range: false)
        if ids.count > 1 {
            model.selectPhoto(ids[1], extending: false, range: true)
            XCTAssertEqual(model.selectedInboxPhotoIDs, Set(ids[0...1]))
        }
        model.activePhotoScrollAnchorID = ids[0]
        XCTAssertEqual(model.selectedPhotoIDs, [galleryID])
        XCTAssertEqual(model.photoScrollAnchorID, galleryID)
        XCTAssertEqual(model.photoFilter, filter)
        model.navigate(to: .photos)
        XCTAssertEqual(model.activeSelectedPhotoID, galleryID)
        XCTAssertEqual(model.activePhotoScrollAnchorID, galleryID)
        model.navigate(to: .inbox)
        XCTAssertEqual(model.activePhotoScrollAnchorID, ids[0])
    }

    /// 添加 opens on its ways in; what is left to look at is a list behind it, whose left column picks what the right side shows.
    func testAddOpensOnItsWaysInWithItsPagesBehind() async throws {
        model.navigate(to: .inbox); await model.reloadInbox()
        XCTAssertNil(model.organizeSection); XCTAssertNil(model.inboxTask); XCTAssertFalse(model.supportsInspector); XCTAssertGreaterThan(model.organizeCounts[.unidentifiedPhotos] ?? 0, 0, "counted all the same")
        XCTAssertNil(model.organizeBackTitle, "nowhere to go back to")
        model.openOrganize(.unidentified); await model.reloadInbox(); XCTAssertEqual(model.organizeBackTitle, AtlasDestination.inbox.title)
        XCTAssertEqual(model.inboxTask, .unidentifiedPhotos); XCTAssertTrue(model.supportsInspector)
        XCTAssertFalse(model.inboxPhotos.isEmpty)
        // Here it is what names the works: beside them, and only its button opens and closes it.
        XCTAssertTrue(model.docksInspector || !model.showsInspector)
        model.setInspectorVisible(false); XCTAssertFalse(model.showsInspector)
        model.selectPhoto(model.inboxPhotos[0].id, extending: false, range: false)
        XCTAssertFalse(model.showsInspector, "choosing a work does not open it")
        model.setInspectorVisible(true); XCTAssertTrue(model.showsInspector)
        model.openOrganize(.csv)
        XCTAssertEqual(model.selection, .inbox); XCTAssertNil(model.inboxTask); XCTAssertFalse(model.supportsInspector)
        model.navigate(to: .photos); model.navigate(to: .inbox)
        XCTAssertEqual(model.organizeSection, .csv, "another page and back keeps the item picked")
        model.navigate(to: .inbox)
        XCTAssertNil(model.organizeSection, "its own icon goes back to the ways in")
        model.navigate(to: .photos); model.navigate(to: .imports)
        XCTAssertEqual(model.selection, .inbox, "an old link to the import page lands on 添加")
        let batch = UUID()
        model.openOrganize(.jpegBatch(batch))
        XCTAssertEqual(model.selectedImportBatchID, batch, "a batch row selects its import")
    }
    /// A batch given up, or with nothing new in it, leads back to the page it was begun on; one begun on 添加 ends there.
    func testABatchGivenUpLeadsBackToWhereItWasBegun() {
        // Shown while the photos are read, and again once they are.
        model.navigate(to: .outings); model.openOrganize(.photos(.originals)); model.openOrganize(.photos(.dropped))
        XCTAssertEqual(model.selection, .inbox); XCTAssertNil(model.organizeBackTitle, "it is cancelled, not gone back from")
        model.leaveBatch(); XCTAssertEqual(model.selection, .outings); XCTAssertNil(model.organizeSection)
        // Another page looked at meanwhile: where it was begun is long left.
        model.openOrganize(.csv); model.navigate(to: .photos); model.navigate(to: .inbox); XCTAssertEqual(model.organizeSection, .csv)
        model.leaveBatch(); XCTAssertEqual(model.selection, .inbox); XCTAssertNil(model.organizeSection)
        model.openOrganize(.csv); model.leaveBatch(); XCTAssertEqual(model.selection, .inbox, "begun there")
        // Added and done with, it ends on 添加, and what is begun there next does too.
        model.navigate(to: .dashboard); model.openOrganize(.photos(.works)); model.showAddPage(); XCTAssertEqual(model.selection, .inbox)
        model.openOrganize(.csv); model.leaveBatch(); XCTAssertEqual(model.selection, .inbox)
    }
    /// A page of 添加 leads back to the page it was opened from, one after another, there or elsewhere in the app.
    func testAPageOfAddLeadsBackToWhereItWasOpened() async {
        let batch = UUID()
        model.navigate(to: .inbox); model.openOrganize(.records); XCTAssertEqual(model.organizeBackTitle, AtlasDestination.inbox.title)
        model.openOrganize(.csvBatch(batch)); XCTAssertEqual(model.organizeBackTitle, "全部记录")
        model.openOrganize(.mappings); XCTAssertEqual(model.organizeBackTitle, "eBird 清单")
        model.leaveOrganizePage(); XCTAssertEqual(model.organizeSection, .csvBatch(batch)); XCTAssertEqual(model.organizeBackTitle, "全部记录")
        model.leaveOrganizePage(); XCTAssertEqual(model.organizeSection, .records); XCTAssertEqual(model.organizeBackTitle, AtlasDestination.inbox.title)
        model.leaveOrganizePage(); XCTAssertNil(model.organizeSection); XCTAssertEqual(model.selection, .inbox); XCTAssertNil(model.organizeBackTitle)
        // From another page, back to that page.
        model.navigate(to: .outings); model.openOrganize(.unplacedPhotos); XCTAssertEqual(model.organizeBackTitle, AtlasDestination.outings.title)
        model.leaveOrganizePage(); XCTAssertEqual(model.selection, .outings)
        // The records of another member give way to the list of one's own.
        model.navigate(to: .inbox); model.openOrganize(.records); model.openOrganize(.csvBatch(batch)); await model.reloadMemberImports()
        XCTAssertEqual(model.organizeSection, .records); XCTAssertEqual(model.organizeBackTitle, AtlasDestination.inbox.title); model.showAddPage()
        // A batch on its way in is finished or cancelled, and is not gone back to.
        model.openOrganize(.csv); XCTAssertNil(model.organizeBackTitle); model.leaveOrganizePage(); XCTAssertEqual(model.organizeSection, .csv)
        model.openOrganize(.mappings); XCTAssertEqual(model.organizeBackTitle, AtlasDestination.inbox.title)
        model.showAddPage()
    }

    func testScopedInboxUsesOnlyRequestedPhotosAndUpdatesAfterAssociation() async throws {
        await model.openInbox()
        let photoID = try XCTUnwrap(model.inboxPhotos.first?.id)
        let store = try await model.workspace.library()
        let taxa = try await store.taxa()
        let taxon = try XCTUnwrap(taxa.first)
        await model.openInbox(photos: [photoID])
        XCTAssertEqual(model.inboxTotal, 1)
        XCTAssertEqual(model.inboxPhotos.map(\.id), [photoID])
        model.selectPhoto(photoID, extending: false, range: false)
        try await model.associateSelectedPhotos(taxonID: taxon.id, status: .candidate, undoManager: nil)
        XCTAssertEqual(model.inboxTotal, 0)
        XCTAssertTrue(model.inboxPhotos.isEmpty)
        XCTAssertTrue(model.selectedInboxPhotoIDs.isEmpty)
        XCTAssertNil(model.selectedInboxPhotoID)
        model.inboxPhotoScope = nil
        await model.reloadInbox()
        // Identified, it leaves the works to identify; once none is left, the latest works come back with their species.
        let stillListed = model.inboxPhotos.contains { $0.id == photoID }
        XCTAssertTrue(!stillListed || model.showsRecentWorks)
        if stillListed { XCTAssertFalse(model.organizeSpeciesNames[photoID]?.isEmpty ?? true) }
    }

    func testFiltersClearInvisiblePhotoSelectionWithoutReopeningInspector() async throws {
        let defaults = UserDefaults.standard
        let keys = ["workspace.inspector.photos.chosen"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) } } }
        model.navigate(to: .photos)
        let originalCount = model.photoTotal
        let photo = try XCTUnwrap(model.photoLibrary.first)
        model.selectPhoto(photo.id, extending: false, range: false)
        model.setInspectorVisible(false)
        model.photoFilter.taxonIDs = [UUID()]
        await model.reloadPhotoLibrary()
        XCTAssertEqual(model.photoTotal, 0)
        XCTAssertTrue(model.selectedPhotoIDs.isEmpty); XCTAssertNil(model.selectedPhotoID)
        XCTAssertFalse(model.showsInspector)
        model.clearPhotoFilters(); await model.reloadPhotoLibrary()
        XCTAssertEqual(model.photoTotal, originalCount)
        XCTAssertFalse(model.showsInspector)
    }

    func testOverviewAllStatisticsClearsYearAndKeepsObserver() async throws {
        let person = try XCTUnwrap(model.snapshot?.people.first?.id)
        model.selectedPersonID = person; model.statisticsYear = 1900
        await model.openOverviewStatistics()
        XCTAssertEqual(model.selection, .statistics); XCTAssertNil(model.statisticsYear)
        XCTAssertEqual(model.selectedPersonID, person)
    }
    private func waitForFeedback(_ value: String) async throws {
        for _ in 0..<100 { if model.photoFeedback == value { return }; try await Task.sleep(for: .milliseconds(20)) }
        XCTFail("Missing completion feedback: " + value)
    }
}

final class FormalLibraryTests: XCTestCase {
    private let formal = URL(fileURLWithPath: "/Users/someone/Library/Application Support/NatureAtlasStudio", isDirectory: true)

    /// Debug builds and the review copy never open the formal library: not as the default, the remembered library or a
    /// choice in 打开资料库…; only a path given at launch is opened as given, and the formal app opens it as usual.
    func testOnlyTheFormalAppOpensTheFormalLibrary() {
        XCTAssertTrue(FormalLibrary.refuses(formal, formalRoot: formal, isFormalBuild: false, explicit: false))
        XCTAssertTrue(FormalLibrary.refuses(URL(fileURLWithPath: formal.path + "/"), formalRoot: formal, isFormalBuild: false, explicit: false), "spelled with a trailing slash")
        XCTAssertFalse(FormalLibrary.refuses(formal, formalRoot: formal, isFormalBuild: true, explicit: false))
        XCTAssertFalse(FormalLibrary.refuses(formal, formalRoot: formal, isFormalBuild: false, explicit: true))
        let review = URL(fileURLWithPath: "/Users/someone/Library/Application Support/NatureAtlasStudio Review/ReviewLib", isDirectory: true)
        XCTAssertFalse(FormalLibrary.refuses(review, formalRoot: formal, isFormalBuild: false, explicit: false))
        XCTAssertFalse(FormalLibrary.refuses(formal.deletingLastPathComponent().appendingPathComponent("NatureAtlasStudio-BeforeV9"), formalRoot: formal, isFormalBuild: false, explicit: false))
    }

    func testAnXcodeTestBuildIsNotTheFormalApp() {
        XCTAssertFalse(FormalLibrary.isFormalBuild)
        XCTAssertTrue(FormalLibrary.message.contains("只由正式版打开"))
    }
}

@MainActor final class OutingRequestTests: XCTestCase {
    /// A link to an outing, its desk or a species' outings turns 出行 to its list at once, so the map it was left on does
    /// not show while the outings are read; a link to the map leaves it on the map.
    func testAListRequestLeavesTheMapAtOnce() {
        let model = AppModel()
        let key = OutingKey(personID: UUID(), date: "2026-12-02", place: "source:L1")
        model.outingsModel.browsing = .map
        model.outingRequest = .desk(key)
        XCTAssertEqual(model.outingsModel.browsing, .list)
        model.outingsModel.browsing = .map
        model.outingRequest = .place(key.place)
        XCTAssertEqual(model.outingsModel.browsing, .map)
        model.outingRequest = .species(UUID(), name: "TEST")
        XCTAssertEqual(model.outingsModel.browsing, .list)
        model.outingsModel.browsing = .calendar
        model.outingRequest = .outing(key)
        XCTAssertEqual(model.outingsModel.browsing, .calendar, "only the map is left; the calendar shows the outing too")
    }
    /// The desk lies over the page as a species' page lies over 图鉴: the page's own icon leaves it.
    func testThePagesOwnIconLeavesTheDesk() {
        let model = AppModel(), outings = model.outingsModel; model.selection = .outings
        let photo = OriginalPhoto(path: "a/DSC_1.NEF", fileSize: 1, modified: 0, capturedAt: "2026-12-02T10:00:00", latitude: nil, longitude: nil, camera: nil)
        outings.openDesk("待鉴定", groups: [OriginalGroup(photos: [photo], cover: photo, coverRegion: nil, candidates: [], decision: nil)])
        model.openPage(.dashboard); model.openPage(.outings); XCTAssertTrue(outings.showsDesk, "coming back from another page it is as it was left")
        model.openPage(.outings); XCTAssertFalse(outings.showsDesk); XCTAssertEqual(model.selection, .outings)
    }
}
