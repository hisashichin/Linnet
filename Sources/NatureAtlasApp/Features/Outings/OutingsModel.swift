import AppKit
import Combine
import CryptoKit
import NatureAtlasCore
import SwiftUI

/// State of the outings page. Everything here is a read-only view; originals and records are never changed.
@MainActor final class OutingsModel: ObservableObject {
    @Published private(set) var outings: [Outing] = [] { didSet { placedPhotos = [:]; outingsPerDay = nil } }
    /// How many of the loaded outings fall on each day, for telling two checklists of one day apart in the list.
    private var outingsPerDay: [String: Int]?
    func sharesDay(_ outing: Outing) -> Bool {
        if outingsPerDay == nil { outingsPerDay = outings.reduce(into: [:]) { $0[$1.date, default: 0] += 1 } }
        return (outingsPerDay?[outing.date] ?? 0) > 1
    }
    /// Outings finished photos were linked to by hand through an observation, by photo (see `outing(of:)`).
    @Published private(set) var photoLinks: [UUID: Set<OutingKey>] = [:] { didSet { placedPhotos = [:] } }
    /// Each photo's outing, kept until the outings or the links change. Every square of the works wall asks for it to
    /// build its right-click menu, and working it out reads the photo's camera data afresh: while the wall scrolled that
    /// was most of the main thread's time.
    private var placedPhotos: [String: PhotoOuting] = [:]
    @Published var selectedID: OutingKey?
    /// The toolbar's search, read as the works wall reads it: words (all must match), each a bird's name in any language,
    /// a place or a date. A species page sends its species' name here.
    @Published var search = "" {
        // Any change to the words, even typing the same name again, is an ordinary search once more.
        didSet { if search != oldValue, onlySpecies != nil { onlySpecies = nil } }
    }
    /// Set by a species page's "在出行中查看": its name is in the search, but only that species counts, not every bird
    /// whose name contains it (白鹭, not 中白鹭 and 大白鹭). Typing in the search goes back to the ordinary search.
    @Published private(set) var onlySpecies: UUID?
    /// The species page's link: its name in the search, matched as that one species.
    func searchOnly(_ taxonID: UUID, name: String) {
        search = name
        onlySpecies = taxonID
    }
    /// Which checklists the left column shows (eBird's complete or incomplete), in every mode; kept, as 图鉴's filters are.
    @Published var checklistKind = OutingChecklistKind(rawValue: UserDefaults.standard.string(forKey: OutingChecklistKind.key) ?? "") ?? .all {
        didSet { UserDefaults.standard.set(checklistKind.rawValue, forKey: OutingChecklistKind.key) }
    }
    /// The list oldest first instead of newest first; kept.
    @Published var oldestFirst = UserDefaults.standard.bool(forKey: "outings.oldestFirst") {
        didSet { UserDefaults.standard.set(oldestFirst, forKey: "outings.oldestFirst") }
    }
    /// The map's level (world, a country, a province) and the place picked on it; the left column lists that level's outings.
    @Published var mapLevel = OutingsMapLevel.world
    @Published var mapPlace: String?
    /// The member whose outings are in `outings`; a link to another member's outing waits until theirs are read.
    private(set) var loadedPerson: UUID?
    /// Takes the map to an outing: its province (or its country when that has no provinces) with its place picked.
    func showOnMap(_ outing: Outing) {
        let country = OutingRegions.country(outing)
        if let province = OutingRegions.province(outing), let country, OutingRegions.hasProvinces(country, in: outings) { mapLevel = .province(province) }
        else if let country { mapLevel = .country(country) }
        else { mapLevel = .world }
        mapPlace = outing.id.place
        select(outing.id)
    }
    var searchWords: [String] { PhotoSearch.split(search) }
    /// The outings the list, the calendar and the map show: those of the chosen kind of checklist, and with a search
    /// those every search word matches.
    var shown: [Outing] {
        let words = searchWords, kind = checklistKind, only = onlySpecies
        guard !words.isEmpty || kind != .all else { return outings }
        if let only { return outings.filter { outing in kind.admits(outing) && outing.species.contains { $0.taxonID == only } } }
        return outings.filter { outing in kind.admits(outing) && words.allSatisfy { matches(outing, $0) } }
    }
    /// Whether the left column shows fewer than all outings (a search or a kind of checklist).
    var narrowed: Bool { !searchWords.isEmpty || checklistKind != .all }
    /// A word matches an outing when it names one of its birds, its place, or its date.
    func matches(_ outing: Outing, _ word: String) -> Bool {
        outing.species.contains { speciesMatches($0, word) } || PhotoSearch.matches(outing, word) || Self.dateMatches(outing.date, word)
    }
    /// The outing's birds that a search word names, for marking them in the list and the outing's page.
    func searchedSpecies(_ outing: Outing) -> [OutingSpecies] {
        let words = searchWords
        guard !words.isEmpty else { return [] }
        return outing.species.filter { species in searchNames(species) }
    }
    /// Whether the search names this species: the one species of a species page's link, else any word matching its names.
    func searchNames(_ species: OutingSpecies) -> Bool {
        if let only = onlySpecies { return species.taxonID == only }
        return searchWords.contains { speciesMatches(species, $0) }
    }
    func speciesMatches(_ species: OutingSpecies, _ word: String) -> Bool {
        let f = species.taxon
        let names = [species.originalName, species.scientificName, f?.chineseName, f?.japaneseName, f?.englishName, species.ebirdCode.flatMap { commonNames[$0] }]
        return names.contains { $0?.localizedCaseInsensitiveContains(word) == true }
    }
    /// The date forms the works wall understands (2026-11-19, 2026年11月, 11月19日, 2026 …) against an outing's day.
    static func dateMatches(_ date: String, _ word: String) -> Bool {
        PhotoSearch.dayPatterns(word).contains { pattern in
            let regex = "^" + NSRegularExpression.escapedPattern(for: pattern).replacingOccurrences(of: "_", with: ".").replacingOccurrences(of: "%", with: ".*")
            return date.range(of: regex, options: .regularExpression) != nil
        }
    }
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var originalsRoot: URL?
    /// Folders chosen by hand for the open outing; their photos count whatever their date or position.
    @Published private(set) var outingFolders: [OutingFolder] = []
    /// Photos in the originals folder that went to no outing: no shooting time, or no outing on their day.
    @Published private(set) var unplacedCount = 0
    /// Photos of the open outing that come from chosen folders rather than the originals folder.
    private var chosenIDs: Set<String> = []
    private let chosen = OriginalsCache.chosenFolders()
    private static let disk = URL(fileURLWithPath: "/", isDirectory: true)
    @Published private(set) var photos: [OriginalPhoto] = []
    @Published private(set) var doubtful: [OriginalPhoto] = []
    @Published private(set) var review: OutingReview? { didSet { openGroupsCache = nil } }
    @Published private(set) var modelMessage: String?
    @Published private(set) var work: Work?
    @Published private(set) var region: BirdRegion?
    @Published private(set) var regionMessage: String?
    /// eBird names by species code, for suggestions that are not on the person's own lists.
    @Published private(set) var commonNames: [String: String] = [:]
    @Published private(set) var originalCounts: [OutingKey: Int] = [:]

    struct Work: Equatable { var title: String; var done: Int; var total: Int? }

    /// A fixed queue, so confirming does not reshuffle what is still to be looked at.
    /// Identifying decides species; picking gives stars that Lightroom shares through the sidecar.
    enum DeskMode: Equatable { case identify, pick }
    struct Desk: Equatable {
        let title: String
        /// The title is a species' name, not a list's ("待鉴定", "本次出行"): said of a photo nobody confirmed, it needs saying so.
        var namesSpecies = false
        var mode = DeskMode.identify
        var groups: [OriginalGroup]
        var index = 0
        var group: OriginalGroup? { groups.indices.contains(index) ? groups[index] : nil }
    }
    struct UndoStep: Equatable { let batchID: UUID; let title: String; let count: Int; let outing: OutingKey; let desk: Desk? }
    @Published private(set) var desk: Desk?
    /// The menu bar's 搜索物种: the desk moves the keyboard to its search field itself (focus set from the menu is lost).
    @Published var deskSearchRequest = 0
    /// The desk covers the page; over the map it waits for the list to come back.
    var showsDesk: Bool { desk != nil && browsing != .map }
    /// `showsDesk` each time it changes, for the toolbar, which watches nothing else here.
    private(set) lazy var deskShown: AnyPublisher<Bool, Never> =
        $desk.combineLatest($browsing).map { $0 != nil && $1 != .map }.removeDuplicates().eraseToAnyPublisher()
    /// 列表, 月历 or 地图, kept while the app runs so coming back to the page shows the view left (not across launches).
    @Published var browsing = OutingsBrowseMode.list
    @Published private(set) var deskMessage: String?
    @Published private(set) var deskError: String?
    @Published private(set) var deciding = false
    @Published private(set) var looking = false
    @Published private(set) var readingDetail = false
    /// The outing whose originals have been read (none until the first read finishes): before that, an empty list of
    /// photos means "not read yet", not "no originals".
    @Published private(set) var readDetailID: OutingKey?
    /// Photos whose suggestions come from a place a person pointed at.
    @Published private(set) var pointedPhotos: Set<String> = []
    var canIdentify: Bool { identifier != nil }
    @Published private(set) var undoStack: [UndoStep] = []
    /// Stars from the .xmp next to each RAW, by photo. Read on every visit, so ratings given in Lightroom show up.
    @Published private(set) var ratings: [String: Int] = [:] { didSet { pickCache = nil } }
    /// Lightroom's pick / reject flag from the same .xmp, by photo.
    @Published private(set) var flags: [String: XMPFlag] = [:] { didSet { pickCache = nil } }
    /// What one write replaced and what it wrote: the stars or the flag, never both, so undoing the flag leaves stars set
    /// just before it alone. Undoing takes back only what was written here: a value Lightroom gave since stays.
    struct RatingStep: Equatable {
        enum Change: Equatable { case rating(from: Int?, to: Int?), flag(from: XMPFlag?, to: XMPFlag?) }
        let photo: OriginalPhoto
        let change: Change
    }
    /// How one write of the stars or the flag went.
    private enum MarkWrite {
        case written(RatingStep)
        /// Not written: the file no longer holds what was expected of it.
        case changedElsewhere
        case failed
        var step: RatingStep? { if case .written(let step) = self { step } else { nil } }
    }
    /// Applies to the whole outing page: species rows, sections and the outing-wide picking queue. 0 shows everything.
    @Published var minimumStars = 0
    /// Show only photos flagged as picked (exclusive with the star filter).
    @Published var onlyPicked = false
    var filtering: Bool { minimumStars > 0 || onlyPicked }
    var filterTitle: String { onlyPicked ? "已留用" : minimumStars >= 5 ? "5★" : "≥\(minimumStars)★" }
    /// One entry per action, so adopting a whole burst is undone at once.
    @Published private(set) var ratingUndo: [[RatingStep]] = []
    /// Suggested stars by photo, from the bird's size and crispness. Shown beside the person's own stars; never written by itself.
    @Published private(set) var autoStars: [String: Int] = [:]
    private var qualities: [String: BirdPhotoQuality] = [:]
    /// The outing's bursts as photo ids, worked out once per load.
    private var bursts: [[String]] = [] { didSet { pickCache = nil } }
    /// Kept until what they are counted from changes: the home page and the outing read them on every draw.
    private var pickCache: (looked: Int, total: Int, picked: Int)?
    private var openGroupsCache: [OriginalGroup]?
    @Published private(set) var measuringStars = false
    @Published private(set) var identifying = false
    /// Photos with a likely bird still waiting for their suggested stars.
    @Published private(set) var starsPending = 0
    /// Photos the model has not read yet. Decided photos count too: their stars still need a reading.
    @Published private(set) var unreadCount = 0
    /// Counts runs that ended by finishing (not by being stopped), so the left rail can tell a finished task from a cancelled one.
    private(set) var completedRuns = 0
    /// Set when the person paused processing on this outing; nothing starts again by itself until they continue.
    @Published private(set) var processingPaused = false
    /// The person asked for processing on this outing, which matters when automatic processing is off in Settings.
    private var processingRequested = false
    /// Identifying starts by itself once per visit, so photos that cannot be read are not tried over and over.
    private var identifyAttempted = false
    static let autoProcessKey = "outings.autoProcess"
    /// On unless turned off in Settings: identify and suggest stars as soon as an outing is opened.
    var autoProcess: Bool { UserDefaults.standard.object(forKey: Self.autoProcessKey) as? Bool ?? true }
    var isProcessing: Bool { identifying || measuringStars }
    /// Paused by the person with photos still to read or rate: the left rail keeps it listed, to continue from there.
    var pausedWithWork: Bool { processingPaused && work == nil && modelMessage == nil && !photos.isEmpty && unreadCount + starsPending > 0 }
    private var worksChanged = false
    private var decisions: [OriginalIdentity: [OriginalDecision]] = [:]
    var labels: [BirdSpeciesLabel] { identifier?.package.labels ?? [] }

    private(set) weak var app: AppModel?
    private var identifier: BirdIdentifier?
    private var task: Task<Void, Never>?
    private var loadedLibrary: UUID?
    private let regions = EBirdRegionStore()
    private var regionAttempts: Set<String> = []
    private let nameStore = EBirdCommonNames()
    private var namesLanguage: NameLanguage?

    var selected: Outing? { outings.first { $0.id == selectedID } }
    var isWorking: Bool { work != nil }
    var pendingCount: Int { review?.pending ?? photos.count }

    /// Reads the member's outings; with `detail`, the open outing's photos too (the home page needs only the list).
    func load(_ app: AppModel, detail: Bool = true) async {
        self.app = app
        guard let library = app.snapshot?.manifest.libraryID else { return }
        if loadedLibrary != library { cancel(); outings = []; selectedID = nil; loadedLibrary = library; undoStack = []; clearDetail() }
        let person = app.selectedPersonID
        // Coming back to 出行 reads again, but sets only what changed: every published set redraws the whole page, which
        // lays out all of an outing's cards at once, so equal values set again made the switch take seconds.
        change(\.loading, outings.isEmpty); change(\.error, nil)
        defer { change(\.loading, false) }
        do {
            let store = try await app.workspace.library()
            let value = try await store.outings(personID: person), links = (try? await store.photoOutingLinks()) ?? [:]
            guard library == app.snapshot?.manifest.libraryID, person == app.selectedPersonID, !Task.isCancelled else { return }
            change(\.outings, value); change(\.photoLinks, links); loadedPerson = person
            // Another member, or the open outing gone after an import: nothing of the last outing stays on show.
            if selected == nil {
                cancel(); clearDetail(); processingPaused = false; processingRequested = false; identifyAttempted = false
                selectedID = value.first?.id
                // Until the new outing is read, it shows as being read rather than as having no originals folder.
                if let outing = selected { originalsRoot = savedRoot(outing.id.personID); readingDetail = originalsRoot != nil }
            }
            change(\.loading, false)
            if detail { await loadDetail() }
        } catch { if !Task.isCancelled { self.error = app.describe(error) } }
    }

    /// How many originals a member's folder holds, and how many of the outings read have some: for the home page's first
    /// steps. A folder never looked through is looked through now, as opening an outing would.
    func originalsHeld(by person: UUID) async -> (photos: Int, outings: Int) {
        guard let root = savedRoot(person) else { return (0, 0) }
        var photos = await cache(root).photos()
        if photos.isEmpty { photos = (try? await cache(root).rescan()) ?? [] }
        let mine = Dictionary(grouping: outings.filter { $0.id.personID == person }, by: \.date)
        var placed = Set<OutingKey>()
        for photo in photos { if let date = photo.date, let day = mine[date], case .placed(let key) = OutingPlacer.place(photo, in: day) { placed.insert(key) } }
        return (photos.count, placed.count)
    }

    /// Read again after photos change (a link made or removed in the photo editor).
    func reloadPhotoLinks(_ store: LibraryStore) async {
        if let links = try? await store.photoOutingLinks() { photoLinks = links }
    }

    /// Which outing a finished photo belongs to. A link made by hand through one of an outing's observations decides;
    /// otherwise the photo's shooting time and GPS go through the rule that places the originals: the only outing of the
    /// day, else the one whose checklists cover the time, else a clearly nearest place. A doubt stays a doubt: the
    /// outings it could be are returned (earliest first) for the person to choose, never the first one in the list.
    func outing(of photo: Photo) -> PhotoOuting {
        let key = photo.id.uuidString + "|\(photo.metadata.revision)"
        if let known = placedPhotos[key] { return known }
        let value = Self.outing(of: photo, in: outings, links: photoLinks)
        placedPhotos[key] = value
        return value
    }
    static func outing(of photo: Photo, in outings: [Outing], links photoLinks: [UUID: Set<OutingKey>]) -> PhotoOuting {
        let mine = photo.fields.photographerPersonID.map { person in outings.filter { $0.id.personID == person } } ?? outings
        if let keys = photoLinks[photo.id] {
            let linked = mine.filter { keys.contains($0.id) }
            if linked.count == 1 { return .one(linked[0]) }
            if linked.count > 1 { return .several(Self.earliestFirst(linked)) }
        }
        guard let captured = photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal else { return .none }
        let capture = PhotoCaptureSummary(json: photo.fields.exifJSON)
        switch OutingPlacer.place(date: String(captured.prefix(10)), seconds: OutingPlacer.seconds(captured, subsecond: photo.fields.subsecond),
                                  latitude: capture.latitude, longitude: capture.longitude, in: mine) {
        case .placed(let key): return mine.first { $0.id == key }.map(PhotoOuting.one) ?? .none
        case .undecided(let keys):
            let list = Self.earliestFirst(mine.filter { keys.contains($0.id) })
            return list.count == 1 ? .one(list[0]) : list.isEmpty ? .none : .several(list)
        case .noOuting, .noDate: return .none
        }
    }
    static func earliestFirst(_ outings: [Outing]) -> [Outing] {
        outings.sorted { ($0.checklists.first?.startTime ?? "", $0.placeName) < ($1.checklists.first?.startTime ?? "", $1.placeName) }
    }

    func select(_ id: OutingKey) {
        guard id != selectedID else { return }
        if !outings.contains(where: { $0.id == id }) { return }
        if isWorking { cancel() }
        selectedID = id; clearDetail(); processingPaused = false; processingRequested = false; identifyAttempted = false
        Task { await loadDetail() }
    }

    private func clearDetail() { photos = []; doubtful = []; review = nil; originalsRoot = nil; region = nil; regionMessage = nil; desk = nil; deskMessage = nil; deskError = nil; decisions = [:]; readingDetail = false; readDetailID = nil; pointedPhotos = []; ratings = [:]; flags = [:]; ratingUndo = []; autoStars = [:]; qualities = [:]; bursts = []; starsPending = 0; unreadCount = 0; outingFolders = []; unplacedCount = 0; chosenIDs = [] }

    /// Where a person's originals folder is kept on this Mac. Settings writes it; the outings page reads it.
    static func originalsKey(library: UUID?, person: UUID) -> String { "outings.originals." + (library?.uuidString ?? "") + "." + person.uuidString }
    private func rootKey(_ person: UUID) -> String { Self.originalsKey(library: loadedLibrary, person: person) }
    /// Roots read at least once this session, so a folder set in Settings is scanned the first time it is needed.
    private var scannedRoots: Set<URL> = []
    /// Originals folders that photos were copied into since they were last read: read again when next opened.
    private var staleRoots: Set<String> = []
    private func savedRoot(_ person: UUID) -> URL? { UserDefaults.standard.string(forKey: rootKey(person)).map { URL(fileURLWithPath: $0, isDirectory: true) } }
    private func cache(_ root: URL) -> OriginalsCache { OriginalsCache.shared(root: root) }
    /// Where a photo's facts and readings are kept: the chosen-folders cache or the originals folder's.
    private func cache(for photo: OriginalPhoto) -> OriginalsCache? { chosenIDs.contains(photo.id) ? chosen : originalsRoot.map(cache) }
    private var usedCaches: [OriginalsCache] { [chosen] + (originalsRoot.map { [cache($0)] } ?? []) }
    private func readings(_ photos: [OriginalPhoto], model: String) async -> [String: BirdPhotoReading] {
        await readings(photos, model: model, chosenIDs: chosenIDs, root: originalsRoot)
    }
    private func readings(_ photos: [OriginalPhoto], model: String, chosenIDs: Set<String>, root: URL?) async -> [String: BirdPhotoReading] {
        var result = await chosen.readings(photos.filter { chosenIDs.contains($0.id) }, model: model)
        if let root { result.merge(await cache(root).readings(photos.filter { !chosenIDs.contains($0.id) }, model: model)) { a, _ in a } }
        return result
    }
    private func qualities(_ photos: [OriginalPhoto], areas: [String: CGRect]) async -> [String: BirdPhotoQuality?] {
        var result = await chosen.qualities(photos.filter { chosenIDs.contains($0.id) }, areas: areas)
        if let root = originalsRoot { result.merge(await cache(root).qualities(photos.filter { !chosenIDs.contains($0.id) }, areas: areas)) { a, _ in a } }
        return result
    }

    // Chosen folders are kept on this Mac, like the originals folder: a path means nothing on another one.
    private func foldersPrefix(_ person: UUID) -> String { "outings.folders." + (loadedLibrary?.uuidString ?? "") + "." + person.uuidString + "|" }
    /// "date|place|S…" for an outing of one checklist; "date|place" for records without one, and for folders chosen
    /// before an outing was one checklist (they still count for the day's only checklist at that place).
    private static func boundKey(_ key: OutingKey) -> String { key.date + "|" + key.place + (key.checklist.isEmpty ? "" : "|" + key.checklist) }
    private func foldersKey(_ key: OutingKey) -> String { foldersPrefix(key.personID) + Self.boundKey(key) }
    private func legacyFoldersKey(_ key: OutingKey) -> String { foldersPrefix(key.personID) + key.date + "|" + key.place }
    /// Whether this is the person's only checklist that day at that place, so folders chosen for the old whole-day
    /// outing are its own.
    private func ownsLegacyFolders(_ key: OutingKey) -> Bool {
        !key.checklist.isEmpty && outings.filter { $0.id.personID == key.personID && $0.date == key.date && $0.id.place == key.place }.count == 1
    }
    /// The folders chosen for an outing, from its own key or, for the day's only checklist at that place, the old one.
    private func folders(for key: OutingKey, in bound: [String: [OutingFolder]]) -> [OutingFolder]? {
        if let own = bound[Self.boundKey(key)] { return own }
        guard let legacy = bound[key.date + "|" + key.place], ownsLegacyFolders(key) else { return nil }
        return legacy
    }
    private func folders(_ key: OutingKey) -> [OutingFolder] { folders(for: key, in: allFolders(key.personID)) ?? [] }
    private func setFolders(_ folders: [OutingFolder], for key: OutingKey) {
        // Saved under the outing's own key from now on; the old whole-day key it came from goes.
        if ownsLegacyFolders(key) { UserDefaults.standard.removeObject(forKey: legacyFoldersKey(key)) }
        if folders.isEmpty { UserDefaults.standard.removeObject(forKey: foldersKey(key)) }
        else { UserDefaults.standard.set(try? JSONEncoder().encode(folders), forKey: foldersKey(key)) }
    }
    /// Every outing of a person that has chosen folders, by "date|place|S…" (or "date|place", see `boundKey`).
    private func allFolders(_ person: UUID) -> [String: [OutingFolder]] {
        let prefix = foldersPrefix(person)
        var result: [String: [OutingFolder]] = [:]
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix(prefix) {
            if let data = value as? Data, let list = try? JSONDecoder().decode([OutingFolder].self, from: data), !list.isEmpty { result[String(key.dropFirst(prefix.count))] = list }
        }
        return result
    }

    /// What reading an outing finds, without setting anything on the page: the open outing is set from it, and the
    /// home page reads the latest complete outing's progress with it whichever outing is open here.
    struct OutingRead {
        var everything: [OriginalPhoto] = []
        var placed: [OriginalPhoto] = []
        var doubts: [OriginalPhoto] = []
        var chosenIDs: Set<String> = []
        var counts: [OutingKey: Int] = [:]
        var unplaced = 0
        var readings: [String: BirdPhotoReading] = [:]
        var decisions: [OriginalIdentity: [OriginalDecision]] = [:]
        var region: BirdRegion?
        var review: OutingReview
        var marks: [String: XMPMarks] = [:]
        var labels: [BirdSpeciesLabel] = []
    }
    private func gather(_ outing: Outing, root originalsRoot: URL?, bound: [String: [OutingFolder]], folders mineFolders: [OutingFolder], app: AppModel) async -> OutingRead {
        let person = outing.id.personID
        // An outing with chosen folders reads only those; photos inside them go nowhere else. The date and position
        // rules sort out everything else in the originals folder.
        let boundPaths = bound.values.flatMap { $0.map(\.path) }
        let everything = originalsRoot == nil ? [] : await cache(originalsRoot!).photos()
        let free = boundPaths.isEmpty ? everything : everything.filter { !OutingFolders.contains($0, root: originalsRoot!, folders: boundPaths) }
        let chosenAll = bound.isEmpty ? [] : await chosen.photos()
        let mine = outings.filter { $0.id.personID == person }, sameDay = mine.filter { $0.date == outing.date }
        var placed: [OriginalPhoto] = [], doubts: [OriginalPhoto] = []
        for photo in free where mineFolders.isEmpty && photo.date == outing.date {
            switch OutingPlacer.place(photo, in: sameDay) {
            case .placed(let key) where key == outing.id: placed.append(photo)
            case .undecided(let keys) where keys.contains(outing.id): doubts.append(photo)
            default: break
            }
        }
        let fromFolders = OutingFolders.photos(chosenAll, root: Self.disk, folders: mineFolders, date: outing.date)
        placed = (placed + fromFolders).sorted { ($0.capturedAt ?? "", $0.subsecond ?? "", $0.path) < ($1.capturedAt ?? "", $1.subsecond ?? "", $1.path) }
        let chosenIDs = Set(fromFolders.map(\.id))
        var counts = originalCounts.filter { $0.key.personID != person }, unplaced = 0
        let byDate = Dictionary(grouping: free.filter { $0.date != nil }, by: { $0.date! })
        unplaced += free.count - byDate.values.reduce(0) { $0 + $1.count }
        for (date, list) in byDate {
            let day = mine.filter { $0.date == date }
            guard !day.isEmpty else { unplaced += list.count; continue }
            for photo in list { if case .placed(let key) = OutingPlacer.place(photo, in: day), folders(for: key, in: bound) == nil { counts[key, default: 0] += 1 } }
        }
        for item in mine { if let list = folders(for: item.id, in: bound) { counts[item.id, default: 0] += OutingFolders.photos(chosenAll, root: Self.disk, folders: list, date: item.date).count } }
        let works = (try? await app.workspace.library().outingWorks(personID: outing.id.personID, date: outing.date)) ?? []
        let labels = identifier?.package.labels ?? [], version = modelVersion
        let readings = await self.readings(placed, model: version, chosenIDs: chosenIDs, root: originalsRoot)
        let decisions = (try? await app.workspace.library().originalDecisions(personID: outing.id.personID, date: outing.date)) ?? [:]
        let known = outing.regionCode == nil ? nil : await regions.cached(outing.regionCode!)
        let current = known == nil ? [] : (try? await app.workspace.library().currentEBirdSpeciesCodes()) ?? []
        let list = known?.including(labels: labels, currentSpecies: current)
        let result = await Task.detached(priority: .userInitiated) { OutingReview.build(species: outing.species, photos: placed, readings: readings, labels: labels, region: list, works: works, decisions: decisions) }.value
        let disk = Self.disk
        let files = Dictionary(placed.compactMap { photo -> (URL, String)? in
            let url = chosenIDs.contains(photo.id) ? disk.appendingPathComponent(photo.path) : originalsRoot?.appendingPathComponent(photo.path)
            return url.map { ($0, photo.id) }
        }, uniquingKeysWith: { a, _ in a })
        let marks = await Task.detached(priority: .userInitiated) {
            // Rejects written by earlier versions as a rating of -1 read as rejects; opening an outing writes nothing.
            let byURL = XMPRating.marks(for: Array(files.keys)).mapValues(\.meaning)
            return Dictionary(byURL.compactMap { url, mark in files[url].map { ($0, mark) } }, uniquingKeysWith: { a, _ in a })
        }.value
        return OutingRead(everything: everything, placed: placed, doubts: doubts, chosenIDs: chosenIDs, counts: counts, unplaced: unplaced, readings: readings,
                          decisions: decisions, region: known, review: result, marks: marks, labels: labels)
    }

    /// How far an outing has got, as the home page's card says it: read from its originals like opening it, but nothing on
    /// the outings page changes and nothing starts (identifying and stars start when it is opened).
    struct Progress: Equatable {
        let outing: OutingKey
        let hasOriginalsSource: Bool
        let photos: Int
        let open: Int
        let looked: Int
        let bursts: Int
    }
    func progress(of outing: Outing) async -> Progress? {
        guard let app else { return nil }
        loadModel()
        let person = outing.id.personID, root = savedRoot(person), bound = allFolders(person), mineFolders = folders(for: outing.id, in: bound) ?? []
        guard root != nil || !mineFolders.isEmpty else { return Progress(outing: outing.id, hasOriginalsSource: false, photos: 0, open: 0, looked: 0, bursts: 0) }
        let read = await gather(outing, root: root, bound: bound, folders: mineFolders, app: app)
        let open = (read.review.rows.flatMap(\.openGroups) + read.review.undecided).reduce(0) { $0 + $1.photos.count }
        let bursts = OutingPlacer.bursts(read.placed).map { $0.map(\.id) }
        let marked = Set(read.marks.filter { ($0.value.rating ?? 0) > 0 || $0.value.flag != nil }.keys)
        let looked = bursts.filter { $0.contains { marked.contains($0) } }.count
        return Progress(outing: outing.id, hasOriginalsSource: true, photos: read.placed.count, open: open, looked: looked, bursts: bursts.count)
    }

    /// Rebuilds the open outing from cached facts. No photo is opened here.
    func loadDetail() async {
        guard let outing = selected, let app else { return }
        let person = outing.id.personID
        change(\.originalsRoot, savedRoot(person))
        loadModel()
        let bound = allFolders(person), mineFolders = folders(for: outing.id, in: bound) ?? []
        change(\.outingFolders, mineFolders)
        guard originalsRoot != nil || !mineFolders.isEmpty else { clearDetail(); review = emptyReview(outing); return }
        // "正在读取原片…" only says something while there is nothing on show yet.
        if photos.isEmpty { change(\.readingDetail, true) }
        defer { if selectedID == outing.id { change(\.readingDetail, false) } }
        let read = await gather(outing, root: originalsRoot, bound: bound, folders: mineFolders, app: app)
        if let root = originalsRoot, !isWorking, (read.everything.isEmpty && scannedRoots.insert(root).inserted) || staleRoots.remove(root.standardizedFileURL.path) != nil {
            readingDetail = false; rescan(); return
        }
        if selectedID == outing.id { change(\.readDetailID, outing.id) }
        let placed = read.placed, doubts = read.doubts, counts = read.counts, unplaced = read.unplaced, readings = read.readings
        let decisions = read.decisions, known = read.region, result = read.review, marks = read.marks, labels = read.labels
        chosenIDs = read.chosenIDs
        // Birds only: a photo gets a suggestion when its own reading sees a bird there (whatever the species), so open
        // water, a splash or a bird already under the surface is left unrated, as are groups set aside as not birds.
        let notBirds = Set(result.notBirds.flatMap(\.photos).map(\.id))
        let areas = result.identifications.filter { id, reading in
            guard !notBirds.contains(id), reading.birdConfidence >= 0.05 else { return false }
            if case .probablyNotBird = reading.presence { return false }
            return true
        }.mapValues(\.region)
        let measured = await qualities(placed, areas: areas)
        guard selectedID == outing.id else { return }
        qualities = measured.compactMapValues { $0 }
        let groups = OutingPlacer.bursts(placed).map { $0.map(\.id) }
        if groups != bursts { bursts = groups }
        change(\.autoStars, AutoRating.stars(qualities, bursts: bursts))
        change(\.ratings, marks.compactMapValues { $0.rating.flatMap { $0 > 0 ? $0 : nil } })
        change(\.flags, marks.compactMapValues(\.flag))
        change(\.originalCounts, counts); change(\.unplacedCount, unplaced); self.decisions = decisions
        change(\.pointedPhotos, Set(readings.filter { $0.value.isPointed }.map(\.key))); change(\.photos, placed); change(\.doubtful, doubts)
        change(\.review, result); change(\.region, known)
        change(\.starsPending, areas.keys.filter { measured[$0] == nil }.count)
        change(\.unreadCount, placed.filter { readings[$0.id] == nil }.count)
        if !processingPaused, autoProcess || processingRequested {
            if unreadCount > 0, identifier != nil, !identifyAttempted, !isWorking { identifyAttempted = true; identify() }
            else if starsPending > 0 { measureStars(areas) }
        }
        if !placed.isEmpty, !labels.isEmpty { await refreshRegion(outing) }
    }

    /// Measures the birds not yet measured, a few at a time, in the background. Reading the photos is all it does.
    private func measureStars(_ areas: [String: CGRect]) {
        guard !isWorking, let outing = selected else { return }
        ScrollActivity.start()
        // Below the interface's priority, so scrolling keeps the processor while the outing is being processed.
        task = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            let known = await self.qualities(self.photos, areas: areas)
            let waiting = self.photos.filter { areas[$0.id] != nil && known[$0.id] == nil }
            guard !waiting.isEmpty, !Task.isCancelled, self.work == nil, !self.processingPaused else { return }
            self.measuringStars = true; self.work = Work(title: "正在自动评星…", done: 0, total: waiting.count)
            var done = 0
            let files = Dictionary(waiting.compactMap { photo in self.url(photo).map { (photo.id, $0) } }, uniquingKeysWith: { a, _ in a })
            await withTaskGroup(of: (OriginalPhoto, BirdPhotoQuality?).self) { group in
                var next = waiting.makeIterator()
                func start() -> Bool {
                    guard let photo = next.next(), let area = areas[photo.id], let url = files[photo.id] else { return false }
                    group.addTask(priority: .utility) { (photo, autoreleasepool { BirdPhotoQuality.measure(url, area: area) }) }
                    return true
                }
                for _ in 0..<4 { _ = start() }
                while let (photo, quality) = await group.next() {
                    if Task.isCancelled { group.cancelAll(); break }
                    await self.cache(for: photo)?.record(quality, area: areas[photo.id]!, for: photo)
                    done += 1
                    if done % 10 == 0 { self.work?.done = done }
                    if done % 200 == 0 { for cache in self.usedCaches { try? await cache.save() } }
                    // The next photo waits while the person scrolls; the ones already measuring finish.
                    await ScrollActivity.waitUntilStill()
                    _ = start()
                }
            }
            for cache in self.usedCaches { try? await cache.save() }
            self.measuringStars = false
            guard !Task.isCancelled else { return }
            self.completedRuns += 1
            self.work = nil
            if self.selectedID == outing.id { await self.loadDetail() }
        }
    }

    /// Asks eBird for the province list at most once per visit. The page works without it.
    private func refreshRegion(_ outing: Outing) async {
        guard let code = outing.regionCode else { regionMessage = "本次出行没有地区代码，候选物种不按地区筛选。"; return }
        if await regions.isFresh(code) { change(\.regionMessage, nil); return }
        let offline = (try? await app?.workspace.library().taxonomySyncSettings().offlineOnly) ?? false
        let key = offline ? nil : EBirdKeychain.read()
        if key == nil { regionMessage = region == nil ? (offline ? "已设为仅使用离线缓存，尚无 \(code) 的地区名录。" : "填写 eBird API 密钥后，将按 \(code) 的地区名录排除不可能出现的候选。") : nil; return }
        guard regionAttempts.insert(code).inserted else { return }
        do {
            let fresh = try await regions.region(code, key: key)
            guard selectedID == outing.id else { return }
            regionMessage = nil
            if fresh != region { await loadDetail() }
        } catch {
            guard selectedID == outing.id else { return }
            if region == nil { regionMessage = (error as? EBirdRegionError)?.errorDescription ?? "无法取得地区名录：" + error.localizedDescription }
        }
    }

    func loadNames(_ language: NameLanguage) async {
        guard namesLanguage != language else { return }
        namesLanguage = language
        commonNames = await nameStore.cached(language)
        let offline = (try? await app?.workspace.library().taxonomySyncSettings().offlineOnly) ?? true
        guard language != .english, !offline else { return }
        guard let fresh = try? await nameStore.names(language) else { namesLanguage = nil; return }
        if namesLanguage == language { commonNames = fresh }
    }

    /// Called when Settings closes, so a newly entered key is used right away.
    func retryRegion() { regionAttempts = []; regionMessage = nil; Task { await loadDetail() } }

    private func emptyReview(_ outing: Outing) -> OutingReview { OutingReview.build(species: outing.species, photos: [], readings: [:], labels: identifier?.package.labels ?? []) }

    // MARK: originals

    /// Called when Settings may have changed a person's originals folder: the open outing reads the new one.
    func originalsChanged() {
        guard let outing = selected else { return }
        let root = savedRoot(outing.id.personID)
        guard root != originalsRoot else { return }
        cancel(); originalsRoot = root
        if let root { scannedRoots.insert(root); rescan() } else { Task { await loadDetail() } }
    }
    /// Photos were just copied into an originals folder: it is read again the next time it is needed, and now if open.
    func originalsAdded(to root: URL) {
        let path = root.standardizedFileURL.path
        if originalsRoot?.standardizedFileURL.path == path, !isWorking { rescan() } else { staleRoots.insert(path) }
    }
    /// Shows a chosen folder in Finder.
    func reveal(_ folder: OutingFolder) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.path, isDirectory: true)]) }

    /// Reads the originals folder and this outing's chosen folders again.
    func rescan() {
        guard originalsRoot != nil || !outingFolders.isEmpty, !isWorking else { return }
        let cache = originalsRoot.map(cache), chosen = chosen, folders = outingFolders.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
        // Photos found by this scan are identified and given suggested stars like the rest.
        identifyAttempted = false
        work = Work(title: "正在读取原片信息…", done: 0, total: nil); error = nil
        task = Task { [weak self] in
            do {
                // The count is shown every 50 files: each update redraws the outing, and a folder holds thousands.
                if let cache { _ = try await cache.rescan { count in guard count % 50 == 0 else { return }; Task { @MainActor in if self?.work != nil { self?.work?.done = count } } } }
                if !folders.isEmpty { try await chosen.rescan(folders: folders) }
                // Free before reloading, so processing can start on what the scan found.
                self?.completedRuns += 1
                self?.work = nil; self?.task = nil
                await self?.loadDetail()
            } catch is CancellationError { return }
            catch { self?.error = "原片目录无法读取：" + error.localizedDescription; self?.work = nil }
        }
    }

    /// Adds folders to this outing by hand. When a folder also holds other days, the person says whether to take those too.
    func chooseFolders() async {
        guard let outing = selected, !isWorking else { return }
        let panel = NSOpenPanel()
        panel.title = "为本次出行指定原片文件夹"
        panel.message = "文件夹中的照片均计入本次出行，不按日期和位置判断。"
        panel.prompt = "指定"
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        guard await panel.begin() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls.map(\.standardizedFileURL)
        work = Work(title: "正在读取文件夹…", done: 0, total: nil); error = nil
        defer { work = nil }
        let found: [OriginalPhoto]
        do { found = try await chosen.rescan(folders: urls) } catch { self.error = "文件夹无法读取：" + error.localizedDescription; return }
        guard !found.isEmpty else { self.error = "所选文件夹里没有 RAW 或相机原片。"; return }
        let day = found.filter { $0.date == outing.date }.count, others = found.count - day
        let label = Self.dayLabel(outing.date)
        // The first folder replaces the automatic placement, so say what leaves the outing.
        let leaving = outingFolders.isEmpty ? photos.count : 0
        let note = leaving > 0 ? "指定后，本次出行仅读取所指定的文件夹；原片总目录中自动归入的 \(leaving) 张不再计入本次出行，全部移除后恢复自动分配。" : ""
        var onlyDay = false
        if others > 0 {
            let alert = NSAlert.atlas()
            if day > 0 {
                alert.messageText = "其中 \(day) 张拍摄于 \(label)，另有 \(others) 张为其他日期。"
                alert.informativeText = (["若相机时间不准确，请选择“全部”。", note].filter { !$0.isEmpty }).joined(separator: "\n\n")
                alert.addButton(withTitle: "仅取 \(label) 的 \(day) 张"); alert.addButton(withTitle: "全部 \(found.count) 张"); alert.addButton(withTitle: "取消")
                switch alert.runModal() { case .alertFirstButtonReturn: onlyDay = true; case .alertSecondButtonReturn: onlyDay = false; default: return }
            } else {
                alert.messageText = "其中没有 \(label) 拍摄的照片（共 \(found.count) 张）。"
                alert.informativeText = (["相机时间可能不准确。是否全部计入本次出行？", note].filter { !$0.isEmpty }).joined(separator: "\n\n")
                alert.addButton(withTitle: "全部计入"); alert.addButton(withTitle: "取消")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
        } else if leaving > 0 {
            let alert = NSAlert.atlas()
            alert.messageText = "指定后，本次出行仅读取所指定的文件夹"
            alert.informativeText = "原片总目录中自动归入的 \(leaving) 张不再计入本次出行；全部移除后恢复自动分配。鉴定结果和星级不受影响。"
            alert.addButton(withTitle: "指定"); alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        var list = folders(outing.id)
        for url in urls {
            list.removeAll { $0.path == url.path }
            list.append(OutingFolder(path: url.path, onlyOutingDate: onlyDay))
        }
        setFolders(list, for: outing.id)
        work = nil; identifyAttempted = false
        await loadDetail()
    }
    func removeFolder(_ folder: OutingFolder) {
        guard let outing = selected, !isWorking else { return }
        setFolders(folders(outing.id).filter { $0.path != folder.path }, for: outing.id)
        Task { await loadDetail() }
    }
    private static func dayLabel(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? "\(parts[1])/\(parts[2])" : date
    }

    // MARK: identification

    private var modelVersion: String { identifier.map { $0.package.manifest.weightsSHA256 + "|v1" } ?? "" }

    /// Where to look, in order: a folder named at launch (tests), one chosen by hand (another model), then the model built
    /// into the app, so a fresh install identifies birds without choosing anything.
    private static func modelDirectories() -> [URL] {
        var result: [URL] = []
        if let path = ProcessInfo.processInfo.environment["NATURE_ATLAS_BIRD_MODEL"], path.hasPrefix("/") { result.append(URL(fileURLWithPath: path, isDirectory: true)) }
        if let path = UserDefaults.standard.string(forKey: "outings.birdModel") { result.append(URL(fileURLWithPath: path, isDirectory: true)) }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("BirdTrace", isDirectory: true) { result.append(bundled) }
        return result
    }

    private func loadModel() {
        guard identifier == nil else { return }
        for directory in Self.modelDirectories() {
            if let package = try? BirdModelPackage(directory: directory), let value = try? BirdIdentifier(package: package) { identifier = value; modelMessage = nil; return }
        }
        modelMessage = "尚未安装识鸟模型，仅能对照清单与原片数量。"
    }

    /// One finished photo on 整理: what the model sees in it, with the day's checklist species first and, when its list is
    /// saved, the province's species. Nil when no model is installed or the file cannot be read.
    func identifyWork(_ url: URL, outing: Outing?, recorded: Set<String>) async -> BirdIdentification? {
        loadModel()
        guard let identifier else { return nil }
        var list: BirdRegion?
        if let code = outing?.regionCode, let known = await regions.cached(code) {
            let current = (try? await app?.workspace.library().currentEBirdSpeciesCodes()) ?? []
            list = known.including(labels: identifier.package.labels, currentSpecies: current)
        }
        return try? await identifier.identify(url, region: list, outing: recorded)
    }

    /// For 设置: the model in use, loading it first if nothing has asked for it yet.
    func installedModel() -> BirdModelManifest? { loadModel(); return identifier?.package.manifest }
    /// A folder chosen in 设置 or on the outings page, rather than the model inside the app.
    var usesChosenModel: Bool { UserDefaults.standard.string(forKey: "outings.birdModel") != nil }
    /// Back to the model inside the app; readings already made stay, those of another model are not reused.
    func useBundledModel() async {
        UserDefaults.standard.removeObject(forKey: "outings.birdModel")
        identifier = nil; loadModel()
        if selected != nil { await loadDetail() }
    }

    func chooseModel() async {
        let panel = NSOpenPanel()
        panel.title = "选择识鸟模型文件夹"; panel.message = "选择包含 BirdTrace.mlmodelc、species.json 和 manifest.json 的文件夹。"
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        guard await panel.begin() == .OK, let url = panel.url else { return }
        do {
            identifier = try BirdIdentifier(package: BirdModelPackage(directory: url))
            UserDefaults.standard.set(url.path, forKey: "outings.birdModel"); modelMessage = nil
            if selected != nil { await loadDetail() }
        } catch { self.error = error.localizedDescription }
    }

    func identify() {
        // Measuring stars waits for the readings it depends on.
        if measuringStars { cancel() }
        guard let identifier, !isWorking, let outing = selected else { return }
        let version = modelVersion, all = photos, caches = usedCaches
        // Where each photo lives and is kept, fixed now: a reload while reading must not move them.
        let places = Dictionary(all.compactMap { photo in url(photo).flatMap { file in cache(for: photo).map { (photo.id, (file, $0)) } } }, uniquingKeysWith: { a, _ in a })
        work = Work(title: "正在识别…", done: 0, total: all.count); error = nil; identifying = true
        ScrollActivity.start()
        task = Task(priority: .utility) { [weak self] in
            guard let known = await self?.readings(all, model: version) else { return }
            let waiting = all.filter { known[$0.id] == nil && places[$0.id] != nil }
            self?.work = Work(title: "正在识别…", done: 0, total: waiting.count)
            var failed = 0
            for (index, photo) in waiting.enumerated() {
                // The model runs on the graphics processor, which the window needs while the person scrolls.
                await ScrollActivity.waitUntilStill()
                if Task.isCancelled { break }
                let (file, cache) = places[photo.id]!
                do { await cache.record(try await identifier.read(file), for: photo, model: version) }
                catch is CancellationError { break }
                catch { failed += 1 }
                if index % 10 == 0 { self?.work?.done = index + 1 }
                if index % 100 == 99 { for cache in caches { try? await cache.save() }; if self?.selectedID == outing.id { await self?.loadDetail() } }
            }
            for cache in caches { try? await cache.save() }
            // A stopped run keeps what it finished, but a newer run owns the progress display.
            if !Task.isCancelled {
                self?.identifying = false
                if failed > 0 { self?.error = "有 \(failed) 张原片无法读取，已跳过。" }
                self?.completedRuns += 1
                self?.work = nil
            }
            if self?.selectedID == outing.id { await self?.loadDetail() }
        }
    }

    // MARK: decisions

    func openDesk(_ title: String, namesSpecies: Bool = false, groups: [OriginalGroup], at index: Int = 0, mode: DeskMode = .identify) {
        guard !groups.isEmpty else { return }
        deskMessage = nil; deskError = nil
        desk = Desk(title: title, namesSpecies: namesSpecies, mode: mode, groups: groups, index: min(max(0, index), groups.count - 1))
    }
    func closeDesk() { desk = nil; deskMessage = nil; deskError = nil }
    /// Switching after the last burst starts the queue again from the top, so confirming a batch and then picking it works.
    /// The queue can hold a burst twice once part of it was confirmed (the rest is put back after it); picking needs each photo once.
    func setDeskMode(_ mode: DeskMode) {
        guard var current = desk else { return }
        current.mode = mode; deskMessage = nil; deskError = nil
        if current.group == nil || mode == .pick {
            var seen = Set<String>(), groups: [OriginalGroup] = []
            for group in current.groups {
                let photos = group.photos.filter { seen.insert($0.id).inserted }
                if photos.isEmpty { continue }
                groups.append(photos.count == group.photos.count ? group : OriginalGroup(photos: photos, cover: photos.contains { $0.id == group.cover.id } ? group.cover : photos[0],
                                                                                      coverRegion: photos.contains { $0.id == group.cover.id } ? group.coverRegion : nil, candidates: group.candidates, decision: group.decision))
            }
            let wasFinished = current.group == nil
            let position = current.group.flatMap { now in groups.firstIndex { $0.photos.contains(where: { $0.id == now.photos[0].id }) } }
            current.groups = groups
            current.index = wasFinished ? 0 : min(position ?? current.index, max(0, groups.count - 1))
        }
        desk = current
    }

    // MARK: stars

    func rating(of photo: OriginalPhoto?) -> Int? { photo.flatMap { ratings[$0.id] } }
    func flag(of photo: OriginalPhoto?) -> XMPFlag? { photo.flatMap { flags[$0.id] } }
    func autoStars(of photo: OriginalPhoto?) -> Int? { photo.flatMap { autoStars[$0.id] } }
    func autoReason(of photo: OriginalPhoto?) -> AutoRating.Reason? {
        guard let photo, let stars = autoStars[photo.id], let quality = qualities[photo.id] else { return nil }
        return AutoRating.reason(quality, stars: stars)
    }
    /// Picking is skimming, not rating every frame: a burst counts as looked at once any photo in it has stars or a flag.
    /// Bursts still waiting for a species, in the order the desk takes them.
    var openGroups: [OriginalGroup] {
        if let openGroupsCache { return openGroupsCache }
        let value = (review?.rows.flatMap(\.openGroups) ?? []) + (review?.undecided ?? [])
        openGroupsCache = value
        return value
    }
    /// From the home page: once the outing is read, the desk opens on what is left to identify.
    func continueIdentifying() async {
        if review == nil { await loadDetail() }
        let open = openGroups
        if !open.isEmpty { openDesk("待鉴定", groups: open) }
    }
    var pickProgress: (looked: Int, total: Int, picked: Int) {
        if let pickCache { return pickCache }
        let looked = bursts.filter { burst in burst.contains { ratings[$0] != nil || flags[$0] != nil } }.count
        let value = (looked, bursts.count, flags.values.filter { $0 == .picked }.count)
        pickCache = value
        return value
    }
    /// Opens picking where it stopped: the first burst nobody has looked at, or the picked photos once every burst was seen.
    func startPicking() {
        let queue = outingGroups
        guard !queue.isEmpty else { return }
        let title = filtering ? "本次出行 \(filterTitle)" : "本次出行"
        if let first = queue.firstIndex(where: { group in !group.photos.contains { ratings[$0.id] != nil || flags[$0.id] != nil } }) {
            openDesk(title, groups: queue, at: first, mode: .pick); return
        }
        let picked = OutingPlacer.bursts(photos.filter { flags[$0.id] == .picked }).map { OriginalGroup(photos: $0, cover: $0[$0.count / 2], coverRegion: nil, candidates: [], decision: nil) }
        if picked.isEmpty { openDesk(title, groups: queue, mode: .pick) } else { openDesk("本次出行 已留用", groups: picked, mode: .pick) }
    }
    /// Unrated photos of the burst that have a suggestion: what adopting the burst would rate.
    func adoptable(_ group: OriginalGroup) -> [OriginalPhoto] { group.photos.filter { ratings[$0.id] == nil && autoStars[$0.id] != nil && canRate($0) } }

    /// Writes the suggested stars as the photo's own, while it has none: neither as last read here nor in the file now. Stars
    /// someone gave are replaced by pressing a number only, so pressing ⏎ again after a refusal writes nothing either.
    @discardableResult
    func adopt(_ photo: OriginalPhoto) async -> Bool {
        guard let value = autoStars[photo.id] else { return false }
        guard ratings[photo.id] == nil else { deskMessage = photo.stem + " 已有星级，未采纳"; return false }
        switch await writeRating(photo, value, ifStill: XMPMarks()) {
        case .written(let step): record([step], true)
        case .changedElsewhere: deskMessage = Self.leftAsChanged([photo], "未采纳"); return false
        case .failed: return false
        }
        deskMessage = photo.stem + "：采纳自动 \(String(repeating: "★", count: value))"
        return true
    }
    /// Adopts the suggestions for the burst's unrated photos only; stars someone already gave are left alone. One undo takes it all back.
    func adoptBurst(_ group: OriginalGroup) async {
        let photos = adoptable(group)
        guard !photos.isEmpty else { deskMessage = "本组没有未评星的照片"; return }
        var steps: [RatingStep] = [], left: [OriginalPhoto] = []
        for photo in photos {
            switch await writeRating(photo, autoStars[photo.id] ?? 0, ifStill: XMPMarks()) {
            case .written(let step): steps.append(step)
            case .changedElsewhere: left.append(photo)
            case .failed: break
            }
        }
        record(steps, true)
        if deskError == nil { deskMessage = "已采纳自动星级：\(steps.count) 张" + (left.isEmpty ? "" : " · " + Self.leftAsChanged(left, "未采纳")) }
    }
    func meetsStars(_ photo: OriginalPhoto) -> Bool {
        if onlyPicked { return flags[photo.id] == .picked }
        return minimumStars <= 0 || (ratings[photo.id] ?? 0) >= minimumStars
    }
    /// Bursts cut down to the photos with enough stars; bursts left empty disappear.
    func filtered(_ groups: [OriginalGroup]) -> [OriginalGroup] {
        guard filtering else { return groups }
        return groups.compactMap { group in
            let kept = group.photos.filter(meetsStars)
            guard !kept.isEmpty else { return nil }
            if kept.count == group.photos.count { return group }
            let cover = kept.contains { $0.id == group.cover.id } ? group.cover : kept.max { (ratings[$0.id] ?? 0) < (ratings[$1.id] ?? 0) } ?? kept[0]
            return OriginalGroup(photos: kept, cover: cover, coverRegion: cover.id == group.cover.id ? group.coverRegion : nil, candidates: group.candidates, decision: group.decision)
        }
    }
    /// Every photo of the outing that passes the star filter, burst by burst, whatever its species.
    var outingGroups: [OriginalGroup] {
        OutingPlacer.bursts(photos.filter(meetsStars)).map { burst in OriginalGroup(photos: burst, cover: burst[burst.count / 2], coverRegion: nil, candidates: [], decision: nil) }
    }
    func canRate(_ photo: OriginalPhoto?) -> Bool { photo.map { OriginalScanner.rawExtensions.contains(($0.path as NSString).pathExtension.lowercased()) } ?? false }

    /// Writes the stars into the .xmp beside the RAW, the same file Lightroom reads and writes. 0 clears.
    @discardableResult
    func rate(_ photo: OriginalPhoto, _ value: Int, remember: Bool = true) async -> Bool {
        guard let step = await writeRating(photo, value).step else { return false }
        record([step], remember)
        return true
    }

    /// Writes Lightroom's flag (picked, rejected or none) into the same .xmp; the stars are left as they are.
    @discardableResult
    func setFlag(_ photo: OriginalPhoto, _ flag: XMPFlag?, remember: Bool = true) async -> Bool {
        guard let step = await writeFlag(photo, flag).step else { return false }
        record([step], remember)
        return true
    }

    /// Writes the stars, or with `expected` only while the file still holds those.
    private func writeRating(_ photo: OriginalPhoto, _ value: Int, ifStill expected: XMPMarks? = nil) async -> MarkWrite {
        await writeMarks(photo, failure: "无法写入星级：") { try XMPRating.write(value, for: $0, ifStill: expected) } written: { [self] before in
            ratings[photo.id] = value == 0 ? nil : value
            deskMessage = photo.stem + (value > 0 ? "：\(String(repeating: "★", count: value))" : "：已清除星级")
            return .rating(from: before.rating, to: value == 0 ? nil : value)
        }
    }
    private func writeFlag(_ photo: OriginalPhoto, _ flag: XMPFlag?, ifStill expected: XMPMarks? = nil) async -> MarkWrite {
        await writeMarks(photo, failure: "无法写入旗标：") { try XMPRating.write(flag: flag, for: $0, ifStill: expected) } written: { [self] before in
            flags[photo.id] = flag
            deskMessage = photo.stem + (flag == .picked ? "：已留用" : flag == .rejected ? "：已排除" : "：已取消旗标")
            return .flag(from: before.flag, to: flag)
        }
    }
    /// One write to a photo's sidecar, in its turn. What it replaces is what the file held at that moment, not what was
    /// last read here: Lightroom may have changed it since.
    private func writeMarks(_ photo: OriginalPhoto, failure: String, _ write: @escaping @Sendable (URL) throws -> XMPRating.Outcome,
                            written: @escaping @MainActor (XMPMarks) -> RatingStep.Change) async -> MarkWrite {
        guard let url = url(photo) else { return .failed }
        guard canRate(photo) else { deskError = XMPRatingError.notRaw.errorDescription; return .failed }
        return await inTurn { [self] in
            do {
                let outcome = try await Task.detached(priority: .userInitiated) { try write(url) }.value
                deskError = nil
                guard outcome.written else {
                    // Shown as it now is.
                    ratings[photo.id] = outcome.before.rating == 0 ? nil : outcome.before.rating; flags[photo.id] = outcome.before.flag
                    return .changedElsewhere
                }
                return .written(RatingStep(photo: photo, change: written(outcome.before)))
            } catch {
                deskError = (error as? XMPRatingError)?.errorDescription ?? failure + error.localizedDescription
                return .failed
            }
        }
    }

    /// The last sidecar write asked for. Each new one waits for it, so writes land in the order they were asked for:
    /// 5 then P both stay, the later of two star presses wins, and each undo step holds what its own write replaced.
    private var lastSidecarWrite: Task<Void, Never>?
    private func inTurn<T: Sendable>(_ body: @escaping @MainActor () async -> T) async -> T {
        let previous = lastSidecarWrite
        let task = Task { @MainActor in
            await previous?.value
            return await body()
        }
        lastSidecarWrite = Task { _ = await task.value }
        return await task.value
    }

    private func record(_ steps: [RatingStep], _ yes: Bool) {
        guard yes, !steps.isEmpty else { return }
        ratingUndo.append(steps); if ratingUndo.count > 200 { ratingUndo.removeFirst() }
    }

    func undoRating() async {
        guard let steps = ratingUndo.popLast() else { return }
        var undone: [OriginalPhoto] = [], left: [OriginalPhoto] = []
        for step in steps.reversed() {
            let done = switch step.change {
            case .rating(let from, let to): await writeRating(step.photo, from ?? 0, ifStill: XMPMarks(rating: to))
            case .flag(let from, let to): await writeFlag(step.photo, from, ifStill: XMPMarks(flag: to))
            }
            switch done { case .written: undone.append(step.photo); case .changedElsewhere: left.append(step.photo); case .failed: break }
        }
        if undone.count == steps.count { deskMessage = "已撤销：" + Self.photos(undone) }
        else if !left.isEmpty { deskMessage = (undone.isEmpty ? "" : "已撤销：" + Self.photos(undone) + " · ") + Self.leftAsChanged(left, "未撤销") }
    }
    /// "DSC_1", or "3 张".
    private static func photos(_ list: [OriginalPhoto]) -> String { list.count == 1 ? list[0].stem : "\(list.count) 张" }
    /// "DSC_1 已在其他软件中修改，未撤销"
    private static func leftAsChanged(_ list: [OriginalPhoto], _ what: String) -> String { photos(list) + " 已在其他软件中修改，" + what }
    func deskSkip() { deskMessage = nil; deskError = nil; desk?.index += 1 }
    func deskMove(_ offset: Int) {
        guard let current = desk else { return }
        deskMessage = nil; deskError = nil
        desk?.index = min(max(0, current.index + offset), current.groups.count - 1)
    }

    /// Where the bird was found in this photo, if the model has looked at it.
    func region(of photo: OriginalPhoto?, in group: OriginalGroup) -> CGRect? {
        guard let photo else { return nil }
        if photo.id == group.cover.id, let region = group.coverRegion { return region }
        return review?.identifications[photo.id]?.region
    }
    /// What the desk zooms to: the bird itself when it can be found near where the model read it (with as much again
    /// around it), else that place. Found once per photo and place, and kept with the readings.
    func deskView(_ photo: OriginalPhoto, area: CGRect?, image: CGImage) async -> CGRect? {
        guard let area else { return nil }
        guard let frame = await birdFrame(photo, area: area, image: image) else { return area }
        return frame.insetBy(dx: -frame.width / 2, dy: -frame.height / 2)
    }
    /// What a card or thumbnail of a photo shows: a square about two birds wide around the bird found near where the
    /// model read it (at least 320 pixels, so a distant bird is not a handful of enlarged pixels), else that place.
    /// Found once and kept with the readings, as for the desk.
    func cardRegion(_ photo: OriginalPhoto, area: CGRect?) async -> CGRect? {
        guard let area else { return nil }
        guard let cache = cache(for: photo) else { return area }
        let frame: CGRect?
        if let known = await cache.frame(path: photo.id, area: area) { frame = known } else {
            guard let url = url(photo), let looked = await BirdFrameFinder.shared.find(url, around: area) else { return area }
            await remember(looked.frame, area: area, photo: photo, in: cache)
            frame = looked.frame
        }
        return frame.map(Self.cardSquare) ?? area
    }
    /// Where the bird is in a photo, as fractions of the picture, for the banner: the bird found near where the model read
    /// it (found once and kept, as for cards), else that place; nil when the model has not looked at the photo.
    func bannerSubject(_ photo: OriginalPhoto) async -> CGRect? {
        guard let reading = review?.identifications[photo.id], reading.imageSize.width > 0, reading.imageSize.height > 0 else { return nil }
        let area = reading.region, size = reading.imageSize
        var frame: CGRect?
        if let cache = cache(for: photo) {
            if let known = await cache.frame(path: photo.id, area: area) { frame = known }
            else if let url = url(photo), let looked = await BirdFrameFinder.shared.find(url, around: area) {
                await remember(looked.frame, area: area, photo: photo, in: cache)
                frame = looked.frame
            }
        }
        let box = frame ?? area
        return CGRect(x: box.minX / size.width, y: box.minY / size.height, width: box.width / size.width, height: box.height / size.height)
    }
    nonisolated static func cardSquare(_ frame: CGRect) -> CGRect {
        let side = max(max(frame.width, frame.height) * 2, 320)
        return CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side).integral
    }
    private func birdFrame(_ photo: OriginalPhoto, area: CGRect, image: CGImage) async -> CGRect? {
        guard let cache = cache(for: photo) else { return nil }
        if let known = await cache.frame(path: photo.id, area: area) { return known }
        let found = await Task.detached(priority: .userInitiated) { BirdIdentifier.birdFrame(in: image, around: area) }.value
        await remember(found, area: area, photo: photo, in: cache)
        return found
    }
    private func remember(_ found: CGRect?, area: CGRect, photo: OriginalPhoto, in cache: OriginalsCache) async {
        await cache.record(frame: found, area: area, path: photo.id)
        // Paging through a burst finds many; they are written together once it rests.
        frameSave?.cancel()
        frameSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            for cache in self.usedCaches { try? await cache.save() }
        }
    }
    private var frameSave: Task<Void, Never>?
    /// The next frame of the burst and the next burst are ready before they are asked for, bird found.
    func preloadDesk(after photo: OriginalPhoto) async {
        guard let desk, let group = desk.group else { return }
        var next: [(photo: OriginalPhoto, group: OriginalGroup)] = []
        if desk.groups.indices.contains(desk.index + 1) {
            let following = desk.groups[desk.index + 1]
            next.append((following.photos.first ?? following.cover, following))
        }
        if let index = group.photos.firstIndex(where: { $0.id == photo.id }), group.photos.indices.contains(index + 1) { next.append((group.photos[index + 1], group)) }
        for item in next {
            if Task.isCancelled { return }
            if let url = url(item.photo), let loaded = await DeskPhotos.shared.photo(url) {
                _ = await deskView(item.photo, area: region(of: item.photo, in: item.group), image: loaded.full)
            }
        }
    }
    func decisions(of photo: OriginalPhoto?) -> [OriginalDecision] { photo.flatMap { OriginalIdentity($0) }.flatMap { decisions[$0] } ?? [] }

    /// Looks again at the place on screen, or lets the search decide by itself. Suggestions only; nothing is confirmed here.
    /// With an adjustment, the identifier reads the brightened picture the person is looking at.
    func identify(_ photo: OriginalPhoto, within place: CGRect?, in group: OriginalGroup, adjustment: DeskAdjustment = DeskAdjustment()) async {
        guard let file = url(photo), let cache = cache(for: photo), let identifier, let outing = selected, !looking, !deciding else { return }
        looking = true; deskError = nil; deskMessage = nil
        defer { looking = false }
        do {
            let reading: BirdPhotoReading
            if let place, !adjustment.isNeutral {
                guard let source = await DeskPhotos.shared.photo(file)?.full,
                      let image = await Task.detached(priority: .userInitiated, operation: { adjustment.render(source) }).value else { throw BirdModelError.unreadableImage }
                reading = try await identifier.read(image, within: place)
            } else if let place { reading = try await identifier.read(file, within: place) } else { reading = try await identifier.read(file) }
            await cache.record(reading, for: photo, model: modelVersion)
            try? await cache.save()
            await loadDetail()
            guard selectedID == outing.id, var current = desk, let index = current.groups.firstIndex(where: { $0.id == group.id && $0.photos == group.photos }),
                  let result = review?.identifications[photo.id] else { return }
            current.groups[index] = OriginalGroup(photos: group.photos, cover: photo, coverRegion: result.region, candidates: result.candidates, decision: group.decision)
            desk = current; pointedPhotos = place == nil ? pointedPhotos.subtracting([photo.id]) : pointedPhotos.union([photo.id])
        } catch { deskError = "无法识别此照片：" + error.localizedDescription }
    }

    /// `adding` keeps what is already decided and stays on the burst, so a second species can follow.
    func decide(_ photos: [OriginalPhoto], choice: OriginalChoice, title: String, group: OriginalGroup? = nil, adding: Bool = false) async {
        guard let outing = selected, let app, !deciding, !looking, !photos.isEmpty else { return }
        deciding = true; deskError = nil; deskMessage = nil
        defer { deciding = false }
        var suggestions: [String: OriginalSuggestion] = [:]
        for photo in photos {
            if let best = review?.identifications[photo.id]?.candidates.first { suggestions[photo.id] = OriginalSuggestion(code: best.label.ebirdCode, score: best.score) }
        }
        do {
            let receipt = try await app.workspace.library().decideOriginals(photos, personID: outing.id.personID, choice: choice, adding: adding, suggestions: suggestions, model: modelVersion)
            guard receipt.count > 0 else { deskMessage = "所选照片已标注\(title)"; return }
            if receipt.worksUpdated > 0 { worksChanged = true }
            undoStack.append(UndoStep(batchID: receipt.batchID, title: title, count: receipt.count, outing: outing.id, desk: desk))
            deskMessage = (adding ? "已添加 \(title)：\(receipt.count) 张" : "已确认 \(receipt.count) 张：\(title)") + (receipt.worksUpdated > 0 ? "，\(receipt.worksUpdated) 张成片已同步" : "")
            if !adding, let desk, let group, desk.group?.id == group.id { advance(past: group, decided: Set(photos.map(\.id))) }
            await loadDetail()
        } catch { deskError = (error as? OriginalDecisionError)?.errorDescription ?? app.describe(error) }
    }

    /// Photos left out of a confirmation come back as their own group right away.
    private func advance(past group: OriginalGroup, decided: Set<String>) {
        guard var current = desk else { return }
        let rest = group.photos.filter { !decided.contains($0.id) }
        if !rest.isEmpty {
            let cover = rest.contains { $0.id == group.cover.id } ? group.cover : rest[rest.count / 2]
            current.groups.insert(OriginalGroup(photos: rest, cover: cover, coverRegion: cover.id == group.cover.id ? group.coverRegion : nil, candidates: group.candidates, decision: nil), at: current.index + 1)
        }
        current.index += 1; desk = current
    }

    func undoDecision() async {
        guard let step = undoStack.last, let app, !deciding else { return }
        deciding = true; deskError = nil; defer { deciding = false }
        do {
            let count = try await app.workspace.library().undoOriginalDecision(batchID: step.batchID)
            undoStack.removeLast(); worksChanged = true
            deskMessage = "已撤销 \(count) 张：\(step.title)"
            // Back to the same burst, with the photos that had been left out where they were.
            if step.outing == selectedID, let before = step.desk, desk?.title == before.title { desk = before }
            await loadDetail()
        } catch { undoStack.removeLast(); deskError = (error as? OriginalDecisionError)?.errorDescription ?? app.describe(error) }
    }

    /// Other pages show the works' new species once this page is left.
    func leave() {
        guard worksChanged, let app else { return }
        worksChanged = false
        Task { await app.refresh() }
    }

    func cancel() { task?.cancel(); task = nil; work = nil; measuringStars = false; identifying = false }

    /// Stop from the progress line: processing pauses (and stays paused), anything else simply stops.
    func stop() { if isProcessing { pauseProcessing() } else { cancel() } }
    func pauseProcessing() { cancel(); processingPaused = true }
    /// Starts or continues identifying and suggesting stars for this outing.
    func resumeProcessing() {
        processingPaused = false; processingRequested = true; identifyAttempted = false
        Task { await loadDetail() }
    }

    /// Sets a published value only when it differs, so reading the same outing again redraws nothing.
    private func change<Value: Equatable>(_ path: ReferenceWritableKeyPath<OutingsModel, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    func url(_ photo: OriginalPhoto) -> URL? {
        chosenIDs.contains(photo.id) ? Self.disk.appendingPathComponent(photo.path) : originalsRoot?.appendingPathComponent(photo.path)
    }
    func reveal(_ photo: OriginalPhoto) { if let url = url(photo) { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
}

/// Looks for the bird in originals shown on cards, two at a time (each decodes a whole preview), in the order asked.
actor BirdFrameFinder {
    static let shared = BirdFrameFinder()
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func find(_ url: URL, around area: CGRect) async -> (frame: CGRect?, size: CGSize)? {
        if running >= 2 { await withCheckedContinuation { waiting.append($0) } } else { running += 1 }
        defer { if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() } }
        guard !Task.isCancelled else { return nil }
        return await Task.detached(priority: .utility) { autoreleasepool { BirdIdentifier.birdFrame(at: url, around: area) } }.value
    }
}

/// Decodes previews off the main thread, a few at a time and in the order they were asked for, and keeps small crops in memory.
actor OriginalThumbnails {
    static let shared = OriginalThumbnails()
    private let cache = NSCache<NSString, NSImage>()
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    init() { cache.totalCostLimit = 300 << 20 }
    func image(_ url: URL, region: CGRect?, side: Int) async -> NSImage? {
        let key = "\(url.path)|\(region.map { "\($0)" } ?? "")|\(side)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        if running >= 3 { await withCheckedContinuation { waiting.append($0) } } else { running += 1 }
        defer { if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() } }
        guard !Task.isCancelled else { return nil }
        let name = key as String
        let value = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            autoreleasepool {
                if let kept = Self.stored(url, key: name) { return kept }
                guard let made = BirdIdentifier.thumbnail(url, region: region, side: side) else { return nil }
                Self.store(made, for: url, key: name)
                return made
            }
        }.value
        guard let value else { return nil }
        let image = NSImage(cgImage: value, size: NSSize(width: value.width, height: value.height))
        cache.setObject(image, forKey: key, cost: value.width * value.height * 4)
        return image
    }

    // A small picture is made by decoding the whole preview inside the RAW (about 24 megapixels), a tenth of a second
    // or more each; kept on disk, an outing opened again, or after a restart, shows its cards at once. The name holds
    // the file's size and change time, so an original replaced under the same name is made again. Only Caches is written.
    nonisolated private static let folder: URL = {
        let bundle = Bundle.main.bundleIdentifier ?? "org.natureatlasstudio.mac"
        return AtlasCaches.root.appendingPathComponent(bundle + "/OriginalThumbnails", isDirectory: true)
    }()
    nonisolated private static func file(_ url: URL, key: String) -> URL? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let date = values.contentModificationDate else { return nil }
        let name = SHA256.hash(data: Data((key + "|\(size)|\(date.timeIntervalSince1970)").utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(String(name.prefix(2)), isDirectory: true).appendingPathComponent(name + ".jpg")
    }
    nonisolated private static func stored(_ url: URL, key: String) -> CGImage? {
        guard let file = file(url, key: key), let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
    nonisolated private static func store(_ image: CGImage, for url: URL, key: String) {
        guard let file = file(url, key: key) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".tmp")
        guard let destination = CGImageDestinationCreateWithURL(temp as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        if CGImageDestinationFinalize(destination) { try? FileManager.default.moveItem(at: temp, to: file) } else { try? FileManager.default.removeItem(at: temp) }
    }
}

/// Where a finished photo belongs: one outing, one of several the person has to choose from, or none that day.
enum PhotoOuting: Equatable {
    case one(Outing)
    case several([Outing])
    case none
    var outing: Outing? { if case .one(let outing) = self { outing } else { nil } }
    /// Every outing it could be: the one, or the several.
    var candidates: [Outing] {
        switch self { case .one(let outing): [outing]; case .several(let list): list; case .none: [] }
    }
}

/// The left column's checklist filter: eBird's complete checklists (every species seen reported), incomplete ones, or all.
enum OutingChecklistKind: String, CaseIterable {
    case all, complete, incomplete
    static let key = "outings.checklistKind"
    func admits(_ outing: Outing) -> Bool {
        switch self { case .all: true; case .complete: outing.isComplete; case .incomplete: !outing.isComplete }
    }
}
