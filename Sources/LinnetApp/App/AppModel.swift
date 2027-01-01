import AppKit
import LinnetCore
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var archiveDisplayRevision = UUID()
    @Published var selection: AtlasDestination? = .dashboard {
        didSet {
            isInspectorPresented = supportsInspector && inspectorPreference
            guard oldValue != selection else { return }
            // What was just done is said where it was done; on the next page it would be about nothing there (⌘Z still undoes it).
            photoFeedback = nil; photoError = nil
            if oldValue?.page == .species { speciesReturn = nil }
            // The way back to a species is that page's alone.
            speciesLeft = nil
            // An outing's finished photos are looked at for this once: the page left, the wall is itself again.
            if oldValue == .photos, photoImportPaths != nil { clearPhotoFilters(); selectedPhotoIDs = []; selectedPhotoID = nil }
        }
    }
    @Published var selectedPersonID: UUID? {
        didSet {
            if oldValue != selectedPersonID {
                // The viewer, open or put aside on another page, and the wall's place belong to the previous member: kept, they
                // would bring back that member's photo, film strip and actions (cover, species) under the new member's name.
                photoBrowserID = nil; photoBrowserContext = nil; isPhotoImmersive = false
                // So does what was just done, whose 撤销 would change a photo that is no longer shown.
                photoFeedback = nil; photoError = nil
                parkedViewers = [:]; photoWallAnchor = nil
                // Nor does a species opened next lead back to the page this one's was opened from.
                speciesReturn = nil; speciesLeft = nil
                // A year chosen on 统计 may be one the next member has nothing of, which read as no records at all.
                statisticsYear = nil
                // Photos being read or checked for the previous member go to that member's folders: let go of them (a copy
                // already running finishes for its member and shows in the background list).
                let copy = PhotoCopyStatus.shared
                if copy.run == nil || copy.run?.finished == true { copy.cancelReading(); copy.pending = nil; copy.run = nil }
                // 整理 lists the new member's imports, and a file being checked becomes theirs.
                if snapshot != nil { Task { await reloadMemberImports() } }
                // An outing being processed in the background is the previous member's: it stops.
                outingsModel.cancel()
            }
            if oldValue != selectedPersonID, !isRestoringBrowsePreferences {
                persistBrowsePreferences(person: oldValue, useCurrentPerson: false)
                restoreBrowsePreferences()
                selectedPhotoIDs = []; selectedPhotoID = nil
            }
            if oldValue != selectedPersonID { emptyPages = []; recallEBird() }
            personalLifeDex.personID = selectedPersonID
            persistPerspective()
        }
    }
    /// The pages found to hold nothing at all for this member, as each was last read (see `isEmpty`).
    @Published private(set) var emptyPages: Set<AtlasDestination> = []
    func found(_ page: AtlasDestination, empty: Bool) {
        if empty { if !emptyPages.contains(page) { emptyPages.insert(page) } } else if emptyPages.contains(page) { emptyPages.remove(page) }
    }
    /// Whether this member has an eBird checklist. Without one, nothing that speaks of checklists is shown; the first import brings it all.
    /// Kept from the last time, so that a page drawn before the outings are read does not change under one's eyes.
    @Published private(set) var usesEBird = false
    private static func eBirdKey(_ person: UUID) -> String { "ebird.used." + person.uuidString }
    func recallEBird() { let value = selectedPersonID.map { UserDefaults.standard.bool(forKey: Self.eBirdKey($0)) } ?? false; if usesEBird != value { usesEBird = value } }
    func found(checklists: Bool) {
        if usesEBird != checklists { usesEBird = checklists }
        guard let person = selectedPersonID, UserDefaults.standard.bool(forKey: Self.eBirdKey(person)) != checklists else { return }
        UserDefaults.standard.set(checklists, forKey: Self.eBirdKey(person))
    }
    var isRestoringBrowsePreferences = false
    /// The photos page's search for each library and member, while the app is open.
    var photoSearches: [String: (words: String, read: [PhotoSearchWord]?)] = [:]
    @Published var filterTaxa: [Taxon] = []
    @Published var filterTaxaError: String?
    var filterTaxaRoot: URL?
    @Published var memberAvatars: [UUID: NSImage] = [:] { didSet { memberAvatarData = nil } }
    /// Which feather (`ReviewPalette`) each member has on their avatar where they have no picture.
    @Published var memberFeathers: [UUID: Int] = [:]
    /// The pictures' files they were made from.
    var memberAvatarData: [UUID: Data]?
    @Published var isActivatingLibrary = false
    var avatarLoadRequest = UUID()
    @Published var isInspectorPresented = false {
        didSet { if supportsInspector { UserDefaults.standard.set(isInspectorPresented, forKey: inspectorPreferenceKey) } }
    }
    @Published var selectedSpeciesID: UUID?
    @Published var photoFeedback: String?
    @Published var photoAssociationCanUndo = false
    @Published var photoBrowserID: UUID?
    @Published var isPhotoImmersive = false
    @Published var photoBrowserContext: PhotoBrowserContext?
    /// A photo the wall should scroll to (after the viewer closes on it).
    @Published var photoRevealRequest: UUID?
    /// The photo at the works wall's top-left when the page was left, so coming back returns there (the page is rebuilt).
    var photoWallAnchor: SquarePlaces.Key?
    /// How far the wall was scrolled beyond the anchor photo's top: positive when part of it was scrolled past, negative
    /// when it sat lower (the numbers or a title above it).
    var photoWallAnchorOffset: CGFloat = 0
    /// How far the wall itself was scrolled, the first step back before the anchor photo is put where it sat.
    var photoWallScrolled: CGFloat = 0
    /// Viewers put aside per page while another page is shown. Whatever brings something new to a page lets go of that page's, or the photo
    /// would lie over it: `navigate(to:showing:)`, `outingRequest` and `openOrganize`.
    var parkedViewers: [AtlasDestination: ParkedViewer] = [:]
    /// The page the species' page was opened from, when that is not 图鉴: its back button leads there. Gone once 图鉴 is left.
    @Published var speciesReturn: AtlasDestination?
    /// The species whose page led to 照片 or 出行: while that page is open, its title is the way back to it.
    @Published private(set) var speciesLeft: SpeciesLeft?
    struct SpeciesLeft: Equatable {
        let id: UUID
        /// Where that page itself leads back to (`speciesReturn`).
        let origin: AtlasDestination?
    }
    /// Follows a link to another page; from a species' own page, with the way back to it.
    func leavingSpecies(_ go: () -> Void) {
        let left = selection == .species ? personalLifeDex.state.path.last.map { SpeciesLeft(id: $0, origin: speciesReturn) } : nil, person = selectedPersonID
        go()
        if let left, selection != .species, selectedPersonID == person { speciesLeft = left }
    }
    /// The photo a species' page was opened from: it opens on that day.
    var speciesPhoto: Photo?
    /// The species' page in the window.
    let speciesPage = SpeciesPageModel()
    /// The viewer's inspector, open unless closed by hand; remembered.
    @Published var viewerInspectorShown = UserDefaults.standard.object(forKey: "viewer.inspector") as? Bool ?? true {
        didSet { UserDefaults.standard.set(viewerInspectorShown, forKey: "viewer.inspector") }
    }
    @Published var speciesNavigation: [UUID] = []
    let personalLifeDex = LifeDexBrowserModel()
    /// One outings model for the outings page and the home page, so both show the same outing and its progress.
    let outingsModel = OutingsModel()
    private(set) lazy var outingMenus = OutingMenus(outingsModel)
    @Published var isSyncingTaxonomy = false
    @Published var taxonomySyncMessage: String?
    /// The taxonomy filled in by itself after an import, shown with the other background work in the left rail.
    @Published var isEnrichingAfterImport = false
    /// Counts the times it went through, for the left rail's finished state.
    var taxonomyEnrichRuns = 0
    /// The left rail's background work: running, paused and just finished.
    lazy var backgroundActivity = BackgroundActivityTracker(model: self)
    let taxonomyHTTPClient = TaxonomyHTTPClient()
    /// Where another page asked 出行 to go. 出行 takes it once its outings are read, then clears it.
    @Published var outingRequest: OutingRequest? {
        // Switched to the list at once: 出行 takes the request only once its outings are read, and until then it showed
        // the map it was left on (继续鉴定 flashed the world map before the desk).
        didSet {
            guard let request = outingRequest else { return }
            parkedViewers[.outings] = nil
            // The outings of one species are a shorter list: sought in it, how far the whole one was scrolled kept the page blank for over a second.
            if case .species = request { ScrollMemory.saved["outings"] = nil }
            if request.opensList, outingsModel.browsing == .map { outingsModel.browsing = .list }
            // The outing opens now, not once the page has read its list again: the last one opened stood there until then.
            if let key = request.outing, key.personID == outingsModel.loadedPerson { outingsModel.select(key) }
            // A link to an outing, a list or the map has to show it: a desk left open covers the page, so it closes before
            // the page is built.
            if case .desk = request {} else { outingsModel.closeDesk() }
        }
    }
    @Published var searchFocusRequest = UUID()
    /// The pages, the toolbar and the open settings are built anew in it (`.id` in RootView and AtlasSettingsView).
    @Published var language = InterfaceLanguage.current {
        didSet { guard language != oldValue else { return }; language.choose(); Task { await refresh() } }
    }
    @Published var appearance = AtlasAppearance(rawValue: UserDefaults.standard.string(forKey: "workspace.appearance") ?? "system") ?? .system {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "workspace.appearance"); appearance.applyFading() }
    }
    @Published var isBrowsingPhotos = false
    @Published var isBrowsingSpecies = false
    @Published private(set) var snapshot: LibrarySnapshot?
    /// The setup assistant, while the open library has nobody in it (see AppModel+Setup).
    @Published var setup: SetupModel?
    /// The page 界面介绍 is at (see PageTour), or nil when it does not show.
    @Published var tourStep: Int?
    /// The year in review while it lies over the window, what the home page's cover says while it opens, and the cover itself.
    @Published var review: ReviewStage?
    var releaseWatch: Task<Void, Never>?
    var reviewWords: AnyView?
    @Published var reviewCover: ReviewCover?
    /// The library and member it belongs to, so another member's never shows.
    var reviewCoverKey = ""
    /// Asked for from the menu: the home page opens it once it is there.
    @Published var wantsReview = false
    /// Set when the assistant has made the library, and taken up by the window once it has its usual size again.
    var introducesPages = false
    @Published private(set) var health: LibraryHealth?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isCheckingHealth = false
    @Published private(set) var isSaving = false
    @Published private(set) var isChoosingLibrary = false
    @Published var photoLibrary: [Photo] = []
    @Published var selectedPhotoID: UUID?
    var photoSelectionAnchorID: UUID?
    var photoSelectionRequestID = UUID()
    @Published var photoScrollAnchorID: UUID?
    @Published var selectedPhotoIDs = Set<UUID>()
    @Published var photoFilter = PhotoBrowseFilter() {
        didSet {
            // Any change to the words is an ordinary search again (see `photoOnlySpecies`).
            if oldValue.search != photoFilter.search, photoOnlySpecies != nil { photoOnlySpecies = nil }
            // Nor does the wall of another search go back to where the last one was left.
            if oldValue.search != photoFilter.search { photoWallAnchor = nil }
            // A cleared search lets go of the photo chosen among its results: the whole wall comes back from its top,
            // where that photo would seldom be (the wall builds as it scrolls, so it cannot be brought there cheaply).
            if !oldValue.search.isEmpty, photoFilter.search.isEmpty, selection == .photos { clearPhotoSelection() }
            if oldValue != photoFilter, !isRestoringBrowsePreferences { persistBrowsePreferences(); schedulePhotoBrowse() }
        }
    }
    /// Set by a species page's "在照片中查看": its name is in the wall's search, but only that species counts, not every
    /// bird whose name contains it. Typing in the search goes back to the ordinary search.
    @Published var photoOnlySpecies: UUID?
    /// The works wall oldest first instead of newest first (its order pill); kept, and not reset by a new filter.
    @Published var photoWallOldestFirst = UserDefaults.standard.bool(forKey: "photos.oldestFirst") {
        didSet {
            guard oldValue != photoWallOldestFirst else { return }
            UserDefaults.standard.set(photoWallOldestFirst, forKey: "photos.oldestFirst")
            Task { await reloadPhotoLibrary() }
        }
    }
    @Published var photoImportPaths: Set<String>? { didSet { if photoImportPaths == nil { photoPathsTitle = nil } } }
    /// What the set of paths stands for when it is not an import batch, such as one outing's works.
    @Published var photoPathsTitle: String?
    /// Bumped when Settings changes someone's originals folder, so an open outing reads the new one.
    @Published var originalsRevision = 0
    @Published var photoTotal = 0
    /// The days of all of them and how many are from each, loaded or not (nil while a list of its own, such as an import's, is shown).
    @Published var photoDays: [String: Int]?
    @Published var photoEditorSelection: PhotoEditorSelection?
    @Published var isEditingArchive = false
    @Published var species: [SpeciesEntry] = []
    @Published var speciesTotal = 0
    @Published var speciesFilter = SpeciesFilter()
    @Published var speciesPhotoScope = SpeciesPhotoScope.all
    @Published var speciesClassificationSearch = ""
    @Published var speciesSort = SpeciesSort.name
    @Published var speciesError: String?
    var photoBrowseRequestID = UUID()
    var speciesRequestID = UUID()
    var photoBrowseTask: Task<Void, Never>?
    var speciesTask: Task<Void, Never>?
    @Published var hasMorePhotos = false
    /// Recovering an import of works left unfinished before works were read from the works folder.
    @Published var isImportingPhotos = false
    @Published var photoMessage: String?
    @Published var photoError: String?
    @Published var photoBrowseError: String?
    @Published var importBatches: [PhotoImportBatch] = []
    @Published var selectedImportBatchID: UUID?
    @Published var importLogItems: [PhotoImportItem] = []
    @Published var photoRecoveryCount = 0
    @Published var csvFile: ObservationImportFile?
    /// Where that file is, and whether it goes to the Trash once imported.
    @Published var csvSource: ChecklistSource?
    @Published var csvAccountID: UUID?
    @Published var csvObserverIDs = Set<UUID>()
    @Published var csvPolicy = ObservationChangePolicy.keepExisting
    @Published var csvPlan: ObservationImportPlan?
    @Published var selectedCSVRowID: Int?
    @Published var csvAccounts: [SourceAccount] = []
    @Published var isPreparingCSV = false
    @Published var isPlanningCSV = false
    @Published var isImportingCSV = false
    @Published var csvProgress: ObservationImportProgress?
    @Published var csvMessage: String?
    @Published var csvError: String?
    /// A file that could not be read at all, so there is nothing to check: said where another is chosen.
    @Published var csvRefusal: CSVRefusal?
    @Published var csvBatches: [ObservationImportBatch] = []
    @Published var selectedCSVBatchID: UUID?
    @Published var csvLog: [ObservationImportLogItem] = []
    /// What the imports and matched names on 整理 were last read for (`reloadObservationData`).
    var observationDataRead: String?
    @Published var csvLogHasMore = false
    @Published var mappings: [TaxonSourceMapping] = []
    @Published var mappingTaxa: [Taxon] = [] {
        didSet { taxaByScientific = Dictionary(mappingTaxa.map { ($0.fields.scientificName.lowercased(), $0) }, uniquingKeysWith: { first, _ in first }) }
    }
    /// The library's species by scientific name, to name a line of an imported file as the atlas names it.
    private(set) var taxaByScientific: [String: Taxon] = [:]
    @Published var mappingHasMore = false
    /// Opening found the formal library in a build that must not open it (see `FormalLibrary`): 打开 or 新建 another.
    @Published var declinedFormalLibrary = false
    @Published var statisticsYear: Int?
    @Published var inboxCategory = InboxCategory.unassociatedPhotos
    /// What 整理's right side shows, picked in its left column; nil until picked, when the most pressing item shows.
    @Published var organizeSection: OrganizeSection?
    /// What was shown on 添加 before the open page, for its way back, and the page of the app it was opened from, or the batch on its
    /// way in was begun on.
    @Published var organizeTrail: [OrganizeSection] = []
    @Published var organizeOrigin: AtlasDestination?
    /// The outings each checklist import brought (`LibraryStore.importedChecklists`), for the member shown.
    @Published var importedChecklists: [UUID: [ImportedChecklist]] = [:]
    /// With every work identified, 整理 shows the latest imported works with their species: the names by photo.
    @Published var organizeSpeciesNames: [UUID: String] = [:]
    /// The batch an import just made: its detail opens with the steps done.
    @Published var justImported: ImportedChecklists?
    @Published var inboxIncludesReferences = false
    @Published var inboxCounts: [InboxCount] = []
    @Published var inboxEntries: [InboxEntry] = []
    @Published var inboxTotal = 0
    @Published var inboxError: String?
    @Published var inboxPhotos: [Photo] = []
    @Published var selectedInboxPhotoIDs = Set<UUID>()
    @Published var selectedInboxPhotoID: UUID?
    @Published var inboxPhotoScrollAnchorID: UUID?
    var inboxPhotoSelectionAnchorID: UUID?
    @Published var inboxScopeName = L("所选照片")
    @Published var inboxPhotoScope: Set<UUID>?
    @Published var isBrowsingInbox = false
    @Published var requestedMappingID: UUID?
    @Published var isMaintenancePresented = false
    @Published var isMaintaining = false
    @Published var maintenanceProgress: LibraryOperationProgress?
    @Published var maintenanceError: String?
    /// Whether what was last said is about the full check, not a backup: each is said under its own card.
    var maintenanceIsCheck = false
    @Published var maintenanceMessage: String?
    @Published var verification: LibraryVerification?
    @Published var backupInspection: BackupInspection?
    @Published var createdBackup: BackupInspection?
    @Published var restoredLibrary: RestoredLibrary?
    var maintenanceTask: Task<Void, Never>?
    var inboxRequest = UUID()
    var csvTask: Task<Void, Never>?
    var csvReadTask: Task<ObservationImportFile, Error>?
    var csvPreviewTask: Task<Void, Never>?
    var csvRequestID = UUID()

    let workspace = LibraryWorkspace()
    /// What the window opens with; only the app's own model plays it.
    let opening: OpeningModel
    init(opens: Bool = false) { opening = OpeningModel(plays: opens) }

    var isBusy: Bool { isLoading || isSaving || isCheckingHealth || isImportingPhotos || isPreparingCSV || isImportingCSV || isEditingArchive || isMaintaining || isSyncingTaxonomy }
    /// The library given at launch: LINNET_LIBRARY_PATH, else the path the review copy carries in its Info.plist.
    var launchLibraryPath: String? {
        if let path = ProcessInfo.processInfo.environment["LINNET_LIBRARY_PATH"], !path.isEmpty { return path }
        if let path = Bundle.main.object(forInfoDictionaryKey: FormalLibrary.bundledPathKey) as? String, !path.isEmpty { return path }
        return nil
    }
    var usesLaunchOverride: Bool { launchLibraryPath != nil }

    var perspectivePeople: [Person] { isActivatingLibrary ? [] : snapshot?.people.filter(\.isAvailableForPerspective) ?? [] }
    var currentPerspectivePerson: Person? { perspectivePeople.first { $0.id == selectedPersonID } }
    var perspectiveName: String { currentPerspectivePerson?.displayName ?? L("没有成员") }

    func loadIfNeeded() async {
        guard snapshot == nil, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false; opening.libraryIsRead() }
        do {
            let root: URL
            let mode: LibraryOpenMode
            if let given = launchLibraryPath {
                let override = (given as NSString).expandingTildeInPath
                guard override.hasPrefix("/") else { throw LibraryError.unsafeLibraryDirectory(override) }
                root = URL(fileURLWithPath: override, isDirectory: true)
                mode = .openOrCreate
            } else if let remembered = LibraryPreferences.restoredRoot() {
                root = remembered
                mode = .existing
            } else {
                root = try LibraryLayout.defaultRoot()
                mode = .openOrCreate
            }
            // Not the formal library unless this is the formal app (or the path was given at launch).
            if FormalLibrary.refuses(root, explicit: usesLaunchOverride) { declinedFormalLibrary = true; opening.giveUp(); return }
            declinedFormalLibrary = false
            isRestoringBrowsePreferences = true
            defer { isRestoringBrowsePreferences = false }
            snapshot = try await workspace.activate(root: root, mode: mode)
            beginSetupIfNeeded()
            opening.decide(setup == nil ? .daily : .first)
            if setup != nil { opening.pageIsReady() }
            // A library opened with records this app never imported (copied, restored, or from before automatic
            // admission) gets its species admitted now, not only after the next import.
            let library = try await connectLibrary()
            if await admitNewSpecies(library) { snapshot = try await library.snapshot() }
            ProvinceShapes.preload(); outingsModel.cancel()
            restorePerspective()
            restoreBrowsePreferences()
            await loadFilterTaxa()
            await reloadMemberAvatars()
            if !usesLaunchOverride { LibraryPreferences.remember(root) }
            await reloadPhotoLibrary()
            await reloadObservationData()
            await reloadSpecies()
            await reloadReviewData()
            watchPhotoFolders()
            watchReleases(library)
            // An import whose names were not matched to the end (no network then, or the app was quit meanwhile): gone on with now.
            if (try? await library.awaitsNamesAfterImport()) == true { Task { await enrichImportedTaxonomyIfEnabled() } }
            else { Task { await countFormsByEBirdRules() } }
        } catch {
            errorMessage = describe(error); opening.giveUp()
        }
    }

    func checkHealth() async {
        guard !isBusy, !isCheckingHealth, let libraryID = snapshot?.manifest.libraryID else { return }
        isCheckingHealth = true
        defer { isCheckingHealth = false }
        do {
            let store = try await workspace.library()
            let result = try await store.checkHealth()
            if snapshot?.manifest.libraryID == libraryID { health = result }
            errorMessage = nil
        } catch {
            errorMessage = describe(error)
        }
    }

    /// New species from imports and confirmed photos are admitted to each member's atlas whenever the library is
    /// opened or refreshed. Returns whether anything was numbered.
    @discardableResult
    /// Where a person's works folder (成片文件夹) is kept on this Mac, beside their originals folder. Settings writes it.
    static func worksKey(library: UUID?, person: UUID) -> String { "photos.works." + (library?.uuidString ?? "") + "." + person.uuidString }

    /// Tells the library each person's works folder on this Mac, so works kept there are read where they are.
    func syncWorksFolders(_ library: LibraryStore) async {
        let id = snapshot?.manifest.libraryID
        var folders: [UUID: URL] = [:]
        for person in snapshot?.people ?? [] {
            if let path = UserDefaults.standard.string(forKey: Self.worksKey(library: id, person: person.id)) { folders[person.id] = URL(fileURLWithPath: path, isDirectory: true) }
        }
        await library.setWorksFolders(folders)
    }

    @discardableResult
    func admitNewSpecies(_ library: LibraryStore) async -> Bool {
        guard let people = try? await library.snapshot().people.filter(\.canPrepareLifeDex).map(\.id), !people.isEmpty else { return false }
        return ((try? await library.autoAdmitLifeDex(personIDs: people)) ?? nil) != nil
    }

    /// Sets it only to another value: the pages on screen are drawn again each time anything here is set, even to what it
    /// was, and a refresh reads a dozen things of which naming one photo changes two or three (75 ms each).
    func settle<Value: Equatable>(_ path: ReferenceWritableKeyPath<AppModel, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    func refresh() async {
        guard !isBusy else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let library = try await workspace.library()
            await admitNewSpecies(library)
            snapshot = try await library.snapshot()
            reconcilePerspective()
            filterTaxaRoot = nil
            await loadFilterTaxa()
            await reloadMemberAvatars()
            await reloadPhotoLibrary()
            await reloadObservationData(onlyIfChanged: true)
            await reloadSpecies()
            await reloadReviewData()
            if errorMessage != nil { errorMessage = nil }
            archiveDisplayRevision = UUID()
        } catch { errorMessage = describe(error) }
    }

    func chooseExistingLibrary() async {
        guard canChooseLibrary else { return }
        isChoosingLibrary = true
        defer { isChoosingLibrary = false }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.title = L10n.text("library.openTitle"); panel.message = L10n.text("library.openMessage")
        panel.prompt = L10n.text("library.open")
        panel.directoryURL = snapshot?.root.deletingLastPathComponent()
        guard await panel.begin() == .OK, let url = panel.url else { return }
        guard url.standardizedFileURL != snapshot?.root.standardizedFileURL else { return }
        guard await confirmDiscardingImportPreviews() else { return }
        await activate(url, mode: .existing)
    }

    func chooseNewLibrary() async {
        guard canChooseLibrary else { return }
        isChoosingLibrary = true
        defer { isChoosingLibrary = false }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.title = L10n.text("library.newTitle"); panel.message = L10n.text("library.newMessage")
        panel.prompt = L10n.text("library.create")
        panel.nameFieldStringValue = L10n.text("library.newDefaultName")
        panel.directoryURL = snapshot?.root.deletingLastPathComponent()
        guard await panel.begin() == .OK, let url = panel.url else { return }
        guard await confirmDiscardingImportPreviews() else { return }
        await activate(url, mode: .create)
    }

    func activate(_ url: URL, mode: LibraryOpenMode) async {
        guard canActivateLibrary else { return }
        if FormalLibrary.refuses(url, explicit: false) { errorMessage = FormalLibrary.message; return }
        persistBrowsePreferences()
        isRestoringBrowsePreferences = true
        isLoading = true; isActivatingLibrary = true
        memberAvatars = [:]; memberFeathers = [:]; avatarLoadRequest = UUID()
        defer { isLoading = false; isActivatingLibrary = false; isRestoringBrowsePreferences = false }
        do {
            let selected = try await workspace.activate(root: url, mode: mode)
            // A photo open large is the last library's.
            speciesPage.flight.stop(); photoBrowserID = nil; photoBrowserContext = nil; isPhotoImmersive = false; parkedViewers = [:]; speciesReturn = nil; speciesLeft = nil
            snapshot = selected; health = nil; errorMessage = nil; declinedFormalLibrary = false
            clearMaintenanceResults()
            setup = nil; beginSetupIfNeeded()
            _ = try await connectLibrary()
            personalLifeDex.clearForLibrary(selected.root, libraryID: selected.manifest.libraryID)
            ProvinceShapes.preload(); outingsModel.cancel()
            restorePerspective()
            await reloadMemberAvatars()
            selectedPhotoID = nil
            selectedPhotoIDs = []; photoFilter = PhotoBrowseFilter(); photoEditorSelection = nil
            selectedSpeciesID = nil; speciesPhotoScope = .all; speciesClassificationSearch = ""; speciesSort = .name
            photoWallAnchor = nil; photoSelectionAnchorID = nil; photoScrollAnchorID = nil; speciesNavigation = []; photoFeedback = nil; photoAssociationCanUndo = false; photoImportPaths = nil
            species = []; speciesFilter = SpeciesFilter(); speciesRequestID = UUID(); speciesError = nil
            photoMessage = nil; photoError = nil; photoBrowseError = nil; selectedImportBatchID = nil
            clearCSVPreview(); csvMessage = nil; selectedCSVBatchID = nil
            resetReviewState()
            filterTaxaRoot = nil; filterTaxa = []; filterTaxaError = nil
            restoreBrowsePreferences()
            await loadFilterTaxa()
            await reloadPhotoLibrary()
            await reloadObservationData()
            await reloadSpecies()
            await reloadReviewData()
            if !usesLaunchOverride { LibraryPreferences.remember(selected.root) }
            watchPhotoFolders()
        } catch { errorMessage = describe(error); await reloadMemberAvatars() }
    }

    private func confirmDiscardingImportPreviews() async -> Bool {
        guard hasPendingImportPreview else { return true }
        let alert = NSAlert.atlas()
        alert.messageText = L("切换资料库？")
        alert.informativeText = L("尚未导入的清单需重新选择。")
        alert.addButton(withTitle: L("切换资料库"))
        alert.addButton(withTitle: L("取消"))
        if let window = NSApp.keyWindow {
            return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
        }
        return alert.runModal() == .alertFirstButtonReturn
    }

    func savePerson(_ input: PersonInput, existing: Person?) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        if let existing, !input.isActive, isOnlyActive(existing) { throw AtlasDataError.invalidField("lastMember") }
        isSaving = true
        defer { isSaving = false }
        let store = try await workspace.library()
        let saved = try await store.savePerson(input, id: existing?.id, expectedRevision: existing?.metadata.revision)
        // Kept from the start: chosen beside those the others have now, and not to change when they change theirs.
        if existing == nil { try await store.setPersonFeather(personID: saved.id, name: MemberFeather.name(MemberFeather.pick(for: saved.id, beside: Array(memberFeathers.values)))) }
        snapshot = try await store.snapshot(); reconcilePerspective(); errorMessage = nil
        if existing == nil { await giveStandardFolders(to: saved); await reloadMemberAvatars() }
        archiveDisplayRevision = UUID()
        await reloadSpecies()
    }

    func saveCamera(_ input: CameraDeviceInput, existing: CameraDevice?) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isSaving = true
        defer { isSaving = false }
        let store = try await workspace.library()
        _ = try await store.saveCamera(input, id: existing?.id, expectedRevision: existing?.metadata.revision)
        snapshot = try await store.snapshot(); errorMessage = nil
    }

    func saveAlias(_ input: CameraAliasInput, existing: CameraAlias?) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isSaving = true
        defer { isSaving = false }
        let store = try await workspace.library()
        _ = try await store.saveCameraAlias(input, id: existing?.id, expectedRevision: existing?.metadata.revision)
        snapshot = try await store.snapshot(); errorMessage = nil
    }

    func describe(_ error: Error) -> String {
        if let dataError = error as? AtlasDataError {
            switch dataError {
            case .duplicateIdentity: return L10n.text("error.duplicate")
            case .staleRevision: return L10n.text("error.staleRevision")
            case .invalidRelationship: return L10n.text("error.relationship")
            case .recordNotFound: return L10n.text("error.notFound")
            case .operationInProgress: return L10n.text("error.busy")
            case .invalidField(let field):
                let key = "validation." + field
                let translated = L10n.text(key)
                return translated == key ? L10n.text("error.invalidInput") : translated
            }
        }
        if let libraryError = error as? LibraryError {
            switch libraryError {
            case .missingManifest, .unsafeLibraryDirectory: return L10n.text("error.notLibrary")
            case .missingDatabase: return L10n.text("error.missingDatabase")
            case .libraryAlreadyExists: return L10n.text("error.nonemptyLibrary")
            case .integrityCheckFailed, .inconsistentMigrationHistory, .libraryIdentityMismatch: return L10n.text("error.integrity")
            case .unsupportedManifestVersion, .unsupportedSchemaVersion: return L10n.text("error.newerLibrary")
            default: break
            }
        }
        return error.localizedDescription
    }

    func reconcilePerspective() {
        let available = snapshot?.people.filter(\.isAvailableForPerspective) ?? []
        if !available.contains(where: { $0.id == selectedPersonID }) { selectedPersonID = available.first?.id }
    }

    func revealLibrary() {
        guard let root = snapshot?.root else { return }
        NSWorkspace.shared.open(root)
    }

    func dismissWorkspaceError() { errorMessage = nil }
}
