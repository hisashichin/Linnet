import AppKit
import Combine
import CryptoKit
import LinnetCore
import SwiftUI

/// State of the outings page. Everything here is a read-only view; originals and records are never changed.
@MainActor final class OutingsModel: ObservableObject {
    @Published private(set) var outings: [Outing] = [] { didSet { placedPhotos = [:]; outingsPerDay = nil; nameMatches = [:] } }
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
    @Published var selectedID: OutingKey? { didSet { if selectedID != oldValue { keepOpen() } } }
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
        // What is left to do changes from day to day: the app does not open on it.
        didSet {
            UserDefaults.standard.set((checklistKind == .unfinished || checklistKind == .gaps ? .all : checklistKind).rawValue, forKey: OutingChecklistKind.key)
            if checklistKind != oldValue { keepOpen() }
        }
    }
    /// With the filter on what is not identified yet, the open outing, if something was left on it when it was opened: done since, it
    /// stays in the list until another is opened or the filter changes. Taken away at once, it left its page open beside a list without it.
    private var kept: OutingKey?
    private func keepOpen() { kept = checklistKind == .unfinished ? selectedID.flatMap { unfinished.contains($0) ? $0 : nil } : nil }
    /// What the shown member could still enter on eBird, read with the photos of no outing (`readUnplaced`).
    @Published var gaps = EBirdGaps()
    /// While one thing is asked after another (`AddAsking`), the rest of the app is read again once, at the end: with thousands
    /// of photos each answer took seconds. `owes`: something changed since.
    var holds = false
    var owes = false
    /// The list oldest first instead of newest first; kept.
    @Published var oldestFirst = UserDefaults.standard.bool(forKey: "outings.oldestFirst") {
        didSet { UserDefaults.standard.set(oldestFirst, forKey: "outings.oldestFirst") }
    }
    /// The map's level (world, a country, a province) and the place picked on it; the left column lists that level's outings.
    @Published var mapLevel = OutingsMapLevel.world
    @Published var mapPlace: String?
    /// The member whose outings are in `outings`; a link to another member's outing waits until theirs are read.
    private(set) var loadedPerson: UUID?
    /// Where the map begins: the only country somebody has been to, else the world, which would show it as a small patch.
    var firstMapLevel: OutingsMapLevel {
        // Photos without a position say of no country; they do not make it two.
        let countries = Set(outings.compactMap { OutingRegions.country($0) })
        return countries.count == 1 ? countries.first.map { .country($0) } ?? .world : .world
    }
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
        func admits(_ outing: Outing) -> Bool {
            switch kind { case .unfinished: unfinished.contains(outing.id) || outing.id == kept; case .gaps: gaps.item(outing.id) != nil; default: kind.admits(outing) }
        }
        if let only { return outings.filter { outing in admits(outing) && outing.species.contains { $0.taxonID == only } } }
        return outings.filter { outing in admits(outing) && words.allSatisfy { matches(outing, $0) } }
    }
    /// Whether the left column shows fewer than all outings (a search or a kind of checklist).
    var narrowed: Bool { !searchWords.isEmpty || checklistKind != .all }
    /// A word matches an outing when it names one of its birds, its place, or its date.
    func matches(_ outing: Outing, _ word: String) -> Bool {
        outing.species.contains { speciesMatches($0, word) } || PhotoSearch.matches(outing, word) || Self.dateMatches(outing.date, word)
    }
    /// The outing's birds that the search names, for its line in the list: the one species of a species page's link, else by the words.
    func searchedSpecies(_ outing: Outing) -> [OutingSpecies] {
        let words = searchWords
        guard !words.isEmpty else { return [] }
        if let only = onlySpecies { return outing.species.filter { $0.taxonID == only } }
        return Self.named(outing.species, by: words, speciesMatches)
    }
    /// The same among an outing's page of birds, those only its photos show too.
    func searchedRows(_ rows: [OutingSpeciesRow], of outing: Outing) -> Set<String> {
        let words = searchWords
        guard !words.isEmpty else { return [] }
        if let only = onlySpecies {
            // An outing made from photos has no checklist for its birds to stand on: there it is known by its scientific name.
            let name = outing.species.first { $0.taxonID == only }?.scientificName
            return Set(rows.filter { row in row.species.map { $0.taxonID == only } ?? (name != nil && (row.decidedTaxon?.scientificName ?? row.label?.scientificName) == name) }.map(\.id))
        }
        return Set(Self.named(rows, by: words) { row, word in
            if let species = row.species { return speciesMatches(species, word) }
            let bird = row.decidedTaxon, label = row.label
            return [bird?.chineseName, bird?.japaneseName, bird?.englishName, bird?.scientificName, label?.englishName, label?.scientificName, label.flatMap { commonNames[$0.ebirdCode] }]
                .contains { PinyinName.found(word, in: $0) }
        }.map(\.id))
    }
    /// The birds the words name. "Common Kingfisher" is the kingfisher, not every bird called Common: one that answers to some of the
    /// words is left out where another answers to those and more. Two birds, a word each, are both found.
    static func named<Bird>(_ birds: [Bird], by words: [String], _ matches: (Bird, String) -> Bool) -> [Bird] {
        let found = birds.compactMap { bird -> (bird: Bird, words: Set<String>)? in
            let own = Set(words.filter { matches(bird, $0) })
            return own.isEmpty ? nil : (bird, own)
        }
        let kinds = Set(found.map(\.words))
        return found.filter { one in !kinds.contains { one.words.isStrictSubset(of: $0) } }.map(\.bird)
    }
    func speciesMatches(_ species: OutingSpecies, _ word: String) -> Bool {
        // The same birds come again in outing after outing: each is compared with a word once.
        let key = species.id + "|" + species.originalName
        if let known = nameMatches[word]?[key] { return known }
        let found = compare(species, word)
        if nameMatches[word] == nil, nameMatches.count > 6 { nameMatches = [:] }
        nameMatches[word, default: [:]][key] = found
        return found
    }
    private func compare(_ species: OutingSpecies, _ word: String) -> Bool {
        let f = species.taxon
        let names = [species.originalName, species.scientificName, f?.chineseName, f?.japaneseName, f?.englishName, species.ebirdCode.flatMap { commonNames[$0] }]
        return names.contains { PinyinName.found(word, in: $0) }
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
    /// Photos of the open outing that a person put there, or gave the time their camera had not recorded (整理 › 未归入的照片).
    @Published private(set) var placedByHand: Set<String> = []
    /// Its finished photos that a person put here.
    @Published private(set) var worksByHand: Set<UUID> = []
    /// What each camera of the open outing's originals recorded, and whether its photos and its checklist are hours apart
    /// (nil too once a person said to leave that be).
    struct Clocks: Equatable { var cameras: [CameraTimes] = []; var mismatch: ClockMismatch? }
    @Published private(set) var clocks = Clocks()
    /// Photos of the open outing that come from chosen folders rather than the originals folder.
    private var chosenIDs: Set<String> = []
    private var chosen: OriginalsCache { OriginalsCache.chosenFolders() }
    /// Every photo in the folders chosen by hand, whichever outing they are for.
    func chosenPhotos() async -> [OriginalPhoto] { await chosen.photos() }
    static let disk = URL(fileURLWithPath: "/", isDirectory: true)
    @Published private(set) var photos: [OriginalPhoto] = []
    @Published private(set) var review: OutingReview? { didSet { openGroupsCache = nil } }
    /// The pictures chosen by hand for this outing's banner and species, by what each is for (`coverSlot`).
    @Published private(set) var covers: [String: Cover] = [:]
    enum Cover: Equatable { case work(UUID, CoverCrop?), original(OriginalPhoto, CoverCrop?) }
    private(set) var coverChoices: [String: CoverChoice] = [:]
    @Published private(set) var modelMessage: String?
    /// Folders the open outing's photos are in that are not there now.
    @Published private(set) var missing: [MissingFolder] = []
    @Published private(set) var work: Work?
    @Published private(set) var region: BirdRegion?
    @Published private(set) var regionMessage: String?
    /// What can be done about it: nothing for a checklist without a place's region.
    enum RegionHelp { case none, key, settings, retry }
    private(set) var regionHelp = RegionHelp.none
    /// eBird names by species code, for suggestions that are not on the person's own lists.
    @Published private(set) var commonNames: [String: String] = [:] { didSet { nameMatches = [:]; prepareNames() } }
    /// Which birds each word of the search names, kept while names and outings stay the same.
    private var nameMatches: [String: [String: Bool]] = [:]
    @Published private(set) var originalCounts: [OutingKey: Int] = [:]
    /// Outings with something left to identify: an original nothing was decided for, or a finished photo without an original
    /// that has no name. The list marks them with a dot; choosing the best photos is not everyone's habit and does not count.
    @Published private(set) var unfinished: Set<OutingKey> = [] { didSet { if kept == nil { keepOpen() } } }
    /// The member's originals decided so far, read once and kept up as the desk decides; read again with the library.
    private var decidedKept: (key: String, originals: Set<OriginalIdentity>)?
    private func decidedOriginals(_ person: UUID, _ library: LibraryStore?) async -> Set<OriginalIdentity> {
        let key = "\(loadedLibrary?.uuidString ?? "")|\(person.uuidString)|\(app?.archiveDisplayRevision.uuidString ?? "")"
        if let decidedKept, decidedKept.key == key { return decidedKept.originals }
        let read = (try? await library?.decidedOriginals(personID: person)) ?? []
        decidedKept = (key, read); return read
    }
    /// The finished photos of each outing, for the list to say of one without originals.
    @Published private(set) var workCounts: [OutingKey: Int] = [:]

    struct Work: Equatable { var title: String; var done: Int; var total: Int? }

    /// A fixed queue, so confirming does not reshuffle what is still to be looked at.
    /// Identifying decides species; picking gives stars that Lightroom shares through the sidecar.
    enum DeskMode: Equatable { case identify, pick }
    /// What the desk goes through: a species' bursts or another part of the page, the whole outing, or what was picked of it.
    /// At the end a part counts by itself.
    enum Reach: Equatable { case part, outing, picks }
    struct Desk: Equatable {
        /// Said of a burst nobody confirmed, while identifying.
        let title: String
        /// The title is a species' name, not a list's ("待鉴定").
        var namesSpecies = false
        var reach = Reach.part
        var mode = DeskMode.identify
        /// The outing page's star filter cut the bursts down to what it shows. (Going on with what nobody marked, it is left out.)
        var isFiltered = false
        var groups: [OriginalGroup]
        var index = 0
        var group: OriginalGroup? { groups.indices.contains(index) ? groups[index] : nil }
    }
    /// `batchID` is that of the originals among them, `works` the finished photos.
    struct UndoStep { let batchID: UUID?; let works: PhotoIdentification?; let title: String; let count: Int; let outing: OutingKey; let desk: Desk? }
    @Published private(set) var desk: Desk?
    /// The menu bar's 搜索物种: the desk moves the keyboard to its search field itself (focus set from the menu is lost).
    @Published var deskSearchRequest = 0
    /// The desk covers the page; over the map it waits for the list to come back.
    var showsDesk: Bool { desk != nil && browsing != .map }
    /// `showsDesk` each time it changes, for the toolbar, which watches nothing else here but the map.
    private(set) lazy var deskShown: AnyPublisher<Bool, Never> =
        $desk.combineLatest($browsing).map { $0 != nil && $1 != .map }.removeDuplicates().eraseToAnyPublisher()
    private(set) lazy var mapShown: AnyPublisher<Bool, Never> = $browsing.map { $0 == .map }.removeDuplicates().eraseToAnyPublisher()
    /// 列表, 月历 or 地图, kept while the app runs so coming back to the page shows the view left (not across launches).
    @Published var browsing = OutingsBrowseMode.list
    @Published private(set) var deskMessage: String?
    @Published private(set) var deskError: String?
    /// The photo an undo was about: the desk goes back to it, so what was taken back is on screen.
    @Published private(set) var deskReturn: String?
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
    var filterTitle: String { onlyPicked ? L("已留用") : minimumStars >= 5 ? "5★" : "≥\(minimumStars)★" }
    /// One entry per action, so adopting a whole burst is undone at once.
    @Published private(set) var ratingUndo: [[RatingStep]] = []
    /// Suggested stars by photo, from the bird's size and crispness. Shown beside the person's own stars; never written by itself.
    @Published private(set) var autoStars: [String: Int] = [:]
    private var qualities: [String: BirdPhotoQuality] = [:]
    /// Photos with a likely bird not measured yet: "no stars yet", where a measured one without any has no bird to judge.
    private var unmeasured: Set<String> = []
    /// Decided photos read in an earlier way, which need no second reading.
    private var settled: Set<String> = []
    /// Photos whose file was gone when their stars were to be measured: not tried again until the folders are looked at anew.
    private var gone: Set<String> = []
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
    private var identifyAttempted = false { didSet { if !identifyAttempted { attempted = [] } } }
    /// Those it was started for: one that came in since (a finished photo added to an outing identified before) starts it again.
    private var attempted: Set<String> = []
    /// What the open outing was last read from, to tell whether photos came in since.
    private var readStamp: String?
    private var stamp: String { "\(app?.archiveDisplayRevision.uuidString ?? "")|\(originalsSeen)" }
    static let autoProcessKey = "outings.autoProcess"
    /// On unless turned off in Settings: identify and suggest stars as soon as an outing is opened.
    var autoProcess: Bool { UserDefaults.standard.object(forKey: Self.autoProcessKey) as? Bool ?? true }
    var isProcessing: Bool { identifying || measuringStars }
    /// Paused by the person with photos still to read or rate: the left rail keeps it listed, to continue from there.
    var pausedWithWork: Bool { processingPaused && work == nil && modelMessage == nil && unreadCount + starsPending > 0 }
    private var worksChanged = false
    private var decisionsMade = 0
    /// Confirmed a moment ago, while the outing is read again with it: the desk's last page shows before that is done.
    private var justDecided: Set<String> = []
    private var decisions: [OriginalIdentity: [OriginalDecision]] = [:]
    var labels: [BirdSpeciesLabel] { identifier?.package.labels ?? [] }

    private(set) weak var app: AppModel?
    private var identifier: BirdIdentifier?
    private var task: Task<Void, Never>?
    private var loadedLibrary: UUID?
    /// The app's own lists of birds by country, read once.
    static let countrySpecies = Bundle.main.url(forResource: "region-species", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? CountrySpecies(data: $0) }
    private let regions = EBirdRegionStore(builtIn: OutingsModel.countrySpecies)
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
        if loadedLibrary != library { cancel(); outings = []; selectedID = nil; loadedLibrary = library; clearDetail() }
        let person = app.selectedPersonID
        // Coming back to 出行 reads again, but sets only what changed: every published set redraws the whole page, which
        // lays out all of an outing's cards at once, so equal values set again made the switch take seconds.
        change(\.loading, outings.isEmpty); change(\.error, nil)
        defer { change(\.loading, false) }
        do {
            let store = try await app.workspace.library()
            let value = try await store.outings(personID: person), links = (try? await store.photoOutingLinks()) ?? [:]
            guard library == app.snapshot?.manifest.libraryID, person == app.selectedPersonID, !Task.isCancelled else { return }
            let known = outings == value && photoLinks == links
            let begins = outings.isEmpty || loadedPerson != person
            change(\.outings, value); change(\.photoLinks, links); loadedPerson = person
            if [.complete, .incomplete, .gaps].contains(checklistKind), !value.contains(where: { !$0.checklists.isEmpty }) { checklistKind = .all }
            if begins { mapPlace = nil; change(\.mapLevel, firstMapLevel) }
            app.found(.outings, empty: value.isEmpty); app.found(checklists: value.contains { !$0.checklists.isEmpty })
            // Another member, or the open outing gone after an import: nothing of the last outing stays on show.
            if selected == nil {
                cancel(); clearDetail(); processingPaused = false; processingRequested = false; identifyAttempted = false
                // The outing a link asks for, when there is one: the latest would only show for a moment before it.
                selectedID = app.outingRequest?.outing.flatMap { OutingIndex(value)[$0] } ?? value.first?.id
                // Until the new outing is read, it shows as being read rather than as having no originals folder.
                if let outing = selected { originalsRoot = savedRoot(outing.id.personID); readingDetail = originalsRoot != nil }
            }
            change(\.loading, false)
            // The outing just opened by a link is being read already, from these same records.
            if detail { if known, let opening, opening.key == selectedID, opening.revision == app.archiveDisplayRevision { await opening.task.value } else { await loadDetail() } }
        } catch { if !Task.isCancelled { self.error = app.describe(error) } }
    }

    /// The same outings with what became of them since: the birds named in those made from photos.
    func take(_ value: [Outing], of person: UUID) { if loadedPerson == person, app?.selectedPersonID == person { change(\.outings, value) } }

    /// What a member's folders hold and how far it is identified, over all outings: for the home page's first steps. An
    /// originals folder never looked through is looked through now, as opening an outing would.
    struct Held: Equatable {
        var originals = 0
        /// Outings with originals placed in them.
        var placed = 0
        /// Outings with photos that all have their species, and the newest that has some without.
        var identified = 0
        var next: OutingKey?
        /// The photos in outings that have no species yet.
        var waiting = 0
    }
    func held(by person: UUID) async -> Held {
        guard let app else { return Held() }
        var photos: [OriginalPhoto] = []
        if let root = savedRoot(person) {
            photos = await cache(root).photos()
            if photos.isEmpty, await !cache(root).wasStopped { photos = (try? await cache(root).rescan(joining: true)) ?? [] }
        }
        let mine = outings.filter { $0.id.personID == person }, sorter = await sorter(mine, person: person, app: app), library = try? await app.workspace.library()
        let decided = await decidedOriginals(person, library), allWorks = (try? await library?.outingWorks(personID: person)) ?? [], links = photoLinks, originals = photos
        let sources = await sources(photos, root: savedRoot(person), of: mine, bound: allFolders(person))
        return await Task.detached(priority: .userInitiated) {
            let sorted = sources.free.map { photo -> (photo: OriginalPhoto, outing: OutingKey?) in
                let item = sorter.sort(photo)
                if case .placed(let key) = item.placement { return (item.photo, key) }
                return (item.photo, nil)
            }
            let homes = Self.shown(sorted, chosen: sources.chosen)
            let works = WorksSorter(outings: mine, links: links).sort(allWorks, originals: Self.all(sorted, chosen: sources.chosen)), open = Self.unfinished(homes, works, decided: decided)
            let placed = Set(homes.compactMap(\.outing))
            let waiting = homes.count { home in home.outing != nil && OriginalIdentity(home.photo).map { !decided.contains($0) } == true } + works.placed.values.joined().count { !$0.isNamed && works.alone.contains($0.photoID) }
            return Held(originals: originals.count, placed: placed.count, identified: placed.union(works.placed.keys).subtracting(open).count, next: mine.first { open.contains($0.id) }?.id, waiting: waiting)
        }.value
    }

    /// Read again after photos change (a link made or removed in the photo editor).
    func reloadPhotoLinks(_ store: LibraryStore) async {
        if let links = try? await store.photoOutingLinks(), links != photoLinks { photoLinks = links }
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
    nonisolated static func outing(of photo: Photo, in outings: [Outing], links photoLinks: [UUID: Set<OutingKey>]) -> PhotoOuting {
        let mine = photo.fields.photographerPersonID.map { person in outings.filter { $0.id.personID == person } } ?? outings
        if let keys = photoLinks[photo.id] {
            let index = OutingIndex(mine), named = Set(keys.compactMap { index[$0] }), linked = mine.filter { named.contains($0.id) }
            if linked.count == 1 { return .one(linked[0]) }
            if linked.count > 1 { return .several(Self.earliestFirst(linked)) }
        }
        guard let captured = photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal else { return .none }
        let capture = PhotoCaptureSummary(json: photo.fields.exifJSON)
        func near(_ keys: [OutingKey]) -> [Outing] {
            let list = mine.filter { keys.contains($0.id) }
            // Far from all of them, it is of none: it waits in 整理 or becomes an outing of its own, as an original does.
            return OutingPlacer.isAway(latitude: capture.latitude, longitude: capture.longitude, from: list) ? [] : earliestFirst(list)
        }
        switch OutingPlacer.place(date: String(captured.prefix(10)), seconds: OutingPlacer.seconds(captured, subsecond: photo.fields.subsecond),
                                  latitude: capture.latitude, longitude: capture.longitude, in: mine) {
        case .placed(let key): return mine.first { $0.id == key }.map(PhotoOuting.one) ?? .none
        case .undecided(let keys):
            let list = near(keys)
            return list.count == 1 ? .one(list[0]) : list.isEmpty ? .none : .several(list)
        case .noOuting, .noDate: return .none
        }
    }
    nonisolated static func earliestFirst(_ outings: [Outing]) -> [Outing] {
        outings.sorted { ($0.startTime ?? "", $0.placeName) < ($1.startTime ?? "", $1.placeName) }
    }

    func select(_ key: OutingKey) {
        // A link may name any of the checklists an outing shows.
        guard let id = OutingIndex(outings)[key], id != selectedID else { return }
        if isWorking { cancel() }
        selectedID = id; clearDetail(); processingPaused = false; processingRequested = false; identifyAttempted = false
        // Until it is read, it shows as being read rather than as having no originals folder.
        originalsRoot = savedRoot(id.personID); readingDetail = originalsRoot != nil || workCounts[id] != nil
        let task = Task { await loadDetail(); if opening?.key == id { opening = nil } }
        opening = (id, app?.archiveDisplayRevision, task)
    }
    /// The reading of an outing just opened, while it runs.
    private var opening: (key: OutingKey, revision: UUID?, task: Task<Void, Never>)?

    /// The open outing is being read and is likely to have photos: how many it had is known once any outing was read.
    var awaitsPhotos: Bool {
        guard photos.isEmpty, loneWorks.isEmpty, readingDetail || work != nil, let selectedID else { return false }
        return originalCounts.isEmpty && workCounts.isEmpty || originalCounts[selectedID, default: 0] + workCounts[selectedID, default: 0] > 0
    }
    /// Whether a species missing from an outing's checklist is on another of that day at that place: nothing is to be added on eBird.
    func isListedNearby(_ row: OutingSpeciesRow, _ outing: Outing) -> Bool {
        let taxa = Set(row.groups.compactMap { $0.decision?.taxonID }), code = row.label?.ebirdCode, name = row.label?.scientificName ?? row.decidedTaxon?.scientificName
        return outings.contains { other in
            other.id != outing.id && other.id.personID == outing.id.personID && other.date == outing.date && other.id.place == outing.id.place
                && other.species.contains { species in species.taxonID.map(taxa.contains) ?? false || code != nil && species.ebirdCode == code || species.scientificName == name }
        }
    }
    /// Finished photos of the open outing whose original is not here.
    var loneWorks: [OutingWork] { review?.loneWorks ?? [] }
    /// Those nobody has named, as photos to identify, and where their files are.
    private(set) var openWorks: [OriginalPhoto] = []
    private var workFiles: [String: URL] = [:]
    /// What the model saw in finished photos is kept apart from the originals folders', which are looked through.
    private static let finished = URL(fileURLWithPath: "/finished photos", isDirectory: true)
    /// Neither originals nor finished photos.
    var hasNoPhotos: Bool { photos.isEmpty && loneWorks.isEmpty }

    private func clearDetail() { covers = [:]; coverChoices = [:]; photos = []; review = nil; originalsRoot = nil; region = nil; regionMessage = nil; desk = nil; deskMessage = nil; deskError = nil; decisions = [:]; readingDetail = false; readDetailID = nil; pointedPhotos = []; ratings = [:]; flags = [:]; ratingUndo = []; undoStack = []; minimumStars = 0; onlyPicked = false; autoStars = [:]; qualities = [:]; bursts = []; starsPending = 0; unreadCount = 0; outingFolders = []; placedByHand = []; worksByHand = []; chosenIDs = []; openWorks = []; workFiles = [:]; missing = []; clocks = Clocks() }

    /// Where a person's originals folder is kept on this Mac. Settings writes it; the outings page reads it.
    static func originalsKey(library: UUID?, person: UUID) -> String { "outings.originals." + (library?.uuidString ?? "") + "." + person.uuidString }
    private func rootKey(_ person: UUID) -> String { Self.originalsKey(library: loadedLibrary, person: person) }
    /// Folders that could not be read, so opening an outing does not try over and over; chosen again in 设置, they are tried again.
    private var unreadableRoots: Set<URL> = []
    /// Originals folders that photos were copied into since they were last read: read again when next opened.
    private var staleRoots: Set<String> = []
    /// Corrected times are being written beside their RAW files.
    var writesTimes = false
    func savedRoot(_ person: UUID) -> URL? { UserDefaults.standard.string(forKey: rootKey(person)).map { URL(fileURLWithPath: $0, isDirectory: true) } }
    func cache(_ root: URL) -> OriginalsCache { OriginalsCache.shared(root: root) }
    /// When the originals folders were last looked through by themselves, and how many of those looks found a change.
    private(set) var originalsLookedAt: Date?
    @Published private(set) var originalsSeen = 0
    /// Where a photo's facts and readings are kept: the chosen-folders cache or the originals folder's.
    private func cache(for photo: OriginalPhoto) -> OriginalsCache? { photo.workID != nil ? cache(Self.finished) : chosenIDs.contains(photo.id) ? chosen : originalsRoot.map(cache) }
    private var usedCaches: [OriginalsCache] { (openWorks.isEmpty ? [] : [cache(Self.finished)]) + [chosen] + (originalsRoot.map { [cache($0)] } ?? []) }
    private func readings(_ photos: [OriginalPhoto], model: String) async -> [String: BirdPhotoReading] {
        await readings(photos, model: model, chosenIDs: chosenIDs, root: originalsRoot)
    }
    /// `earlier`: those made when the app looked at photos in another way, instead of today's.
    private func readings(_ photos: [OriginalPhoto], model: String, chosenIDs: Set<String>, root: URL?, earlier: Bool = false) async -> [String: BirdPhotoReading] {
        func kept(_ photos: [OriginalPhoto], in cache: OriginalsCache) async -> [String: BirdPhotoReading] {
            earlier ? await cache.earlierReadings(photos, model: model) : await cache.readings(photos, model: model)
        }
        // Asked even of no photos: a folder being looked through for the first time answers once it has been.
        var result = await kept(photos.filter { chosenIDs.contains($0.id) }, in: chosen)
        if let root { result.merge(await kept(photos.filter { $0.workID == nil && !chosenIDs.contains($0.id) }, in: cache(root))) { a, _ in a } }
        let works = photos.filter { $0.workID != nil }
        if !works.isEmpty { result.merge(await kept(works, in: cache(Self.finished))) { a, _ in a } }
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
    private func ownsLegacyFolders(_ key: OutingKey, among list: [Outing]? = nil) -> Bool {
        !key.checklist.isEmpty && (list ?? outings).filter { $0.id.personID == key.personID && $0.date == key.date && $0.id.place == key.place }.count == 1
    }
    /// The folders chosen for an outing, from its own key or, for the day's only checklist at that place, the old one.
    /// `among`: the outings to look for lists shown together in, those loaded here when nil.
    func folders(for key: OutingKey, in bound: [String: [OutingFolder]], among list: [Outing]? = nil) -> [OutingFolder]? {
        guard !bound.isEmpty else { return nil }
        if let own = bound[Self.boundKey(key)] { return own }
        // Chosen for another of the checklists shown together here.
        let others = listKeys(key, among: list).compactMap { bound[Self.boundKey($0)] }.flatMap { $0 }
        if !others.isEmpty { return others.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
        guard let legacy = bound[key.date + "|" + key.place], ownsLegacyFolders(key, among: list) else { return nil }
        return legacy
    }
    private func folders(_ key: OutingKey) -> [OutingFolder] { folders(for: key, in: allFolders(key.personID)) ?? [] }
    /// The keys of every checklist an outing shows.
    private func listKeys(_ key: OutingKey, among list: [Outing]? = nil) -> [OutingKey] {
        ((list ?? outings).first { $0.id == key }?.checklists ?? []).map { OutingKey(personID: key.personID, date: key.date, place: key.place, checklist: $0.submissionID) }
    }
    private func setFolders(_ folders: [OutingFolder], for key: OutingKey) {
        for other in listKeys(key) where other != key { UserDefaults.standard.removeObject(forKey: foldersKey(other)) }
        // Saved under the outing's own key from now on; the old whole-day key it came from goes.
        if ownsLegacyFolders(key) { UserDefaults.standard.removeObject(forKey: legacyFoldersKey(key)) }
        if folders.isEmpty { UserDefaults.standard.removeObject(forKey: foldersKey(key)) }
        else { UserDefaults.standard.set(try? JSONEncoder().encode(folders), forKey: foldersKey(key)) }
    }
    /// Every outing of a person that has chosen folders, by "date|place|S…" (or "date|place", see `boundKey`).
    func allFolders(_ person: UUID) -> [String: [OutingFolder]] {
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
        var chosenIDs: Set<String> = []
        var counts: [OutingKey: Int] = [:]
        var byHand: Set<String> = []
        var workCounts: [OutingKey: Int] = [:]
        var unfinished: Set<OutingKey> = []
        var worksByHand: Set<UUID> = []
        var unplaced = UnplacedPhotos()
        var readings: [String: BirdPhotoReading] = [:]
        /// Read when the app looked at photos in another way: shown meanwhile, and read again where nobody decided yet.
        var outdated: Set<String> = []
        var decisions: [OriginalIdentity: [OriginalDecision]] = [:]
        var region: BirdRegion?
        var review: OutingReview
        var marks: [String: XMPMarks] = [:]
        var labels: [BirdSpeciesLabel] = []
        var workFiles: [String: URL] = [:]
    }
    private typealias Home = (photo: OriginalPhoto, outing: OutingKey?)
    private typealias Chosen = (key: OutingKey, photos: [OriginalPhoto])
    /// A member's originals as the outings take them: those of the originals folder, which go by date and position, and those of the
    /// folders chosen for an outing. Photos inside such folders go nowhere else.
    private func sources(_ everything: [OriginalPhoto], root: URL?, of outings: [Outing], bound: [String: [OutingFolder]]) async -> (free: [OriginalPhoto], chosen: [Chosen]) {
        guard !bound.isEmpty else { return (everything, []) }
        let paths = bound.values.flatMap { $0.map(\.path) }, all = await chosen.photos(), disk = Self.disk
        let own = outings.compactMap { item in folders(for: item.id, in: bound).map { (key: item.id, date: item.date, folders: $0) } }
        // Each photo's path is held against each folder's: over a second for a hundred thousand of them.
        return await Task.detached(priority: .userInitiated) { () -> (free: [OriginalPhoto], chosen: [Chosen]) in
            (root.map { root in everything.filter { !OutingFolders.contains($0, root: root, folders: paths) } } ?? [],
             own.map { ($0.key, OutingFolders.photos(all, root: disk, folders: $0.folders, date: $0.date)) })
        }.value
    }
    private nonisolated static func all(_ sorted: [Home], chosen: [Chosen]) -> [Home] { chosen.reduce(into: sorted) { all, own in all += own.photos.map { ($0, own.key) } } }
    /// Those the outings show: one with chosen folders shows only these, whatever else its day brought.
    private nonisolated static func shown(_ sorted: [Home], chosen: [Chosen]) -> [Home] {
        guard !chosen.isEmpty else { return sorted }
        let own = Set(chosen.map(\.key))
        return all(sorted.filter { home in home.outing.map { !own.contains($0) } ?? true }, chosen: chosen)
    }
    /// The outings with something left to identify, birds or not, as `OutingReview.openGroups` has it for one of them: an original
    /// nobody decided on, or a finished photo without one and without a name.
    private nonisolated static func unfinished(_ homes: [(photo: OriginalPhoto, outing: OutingKey?)], _ works: WorksSorter.Sorted, decided: Set<OriginalIdentity>) -> Set<OutingKey> {
        var result = Set(works.placed.filter { $0.value.contains { !$0.isNamed && works.alone.contains($0.photoID) } }.keys)
        for (photo, key) in homes {
            guard let key, !result.contains(key), let identity = OriginalIdentity(photo), !decided.contains(identity) else { continue }
            result.insert(key)
        }
        return result
    }
    private func gather(_ outing: Outing, root originalsRoot: URL?, bound: [String: [OutingFolder]], app: AppModel) async -> OutingRead {
        let person = outing.id.personID
        let everything = originalsRoot == nil ? [] : await cache(originalsRoot!).photos()
        let mine = outings.filter { $0.id.personID == person }, sorter = await sorter(mine, person: person, app: app)
        let (free, chosenOf) = await sources(everything, root: originalsRoot, of: mine, bound: bound)
        // An outing with chosen folders reads only those. Sorted away from the main thread: a folder may hold tens of thousands.
        let own = Set(chosenOf.map(\.key)), open = outing.id, today = Self.today()
        let library = try? await app.workspace.library(), allWorks = (try? await library?.outingWorks(personID: person)) ?? [], links = photoLinks
        let decidedAll = await decidedOriginals(person, library)
        let sorted = await Task.detached(priority: .userInitiated) {
            var placed: [OriginalPhoto] = [], byHand: Set<String> = [], counts: [OutingKey: Int] = [:], without: [OriginalsSorter.Sorted] = [], homes: [(photo: OriginalPhoto, outing: OutingKey?)] = []
            for photo in free {
                let item = sorter.sort(photo)
                guard case .placed(let key) = item.placement else { without.append(item); homes.append((item.photo, nil)); continue }
                homes.append((item.photo, key))
                guard !own.contains(key) else { continue }
                counts[key, default: 0] += 1
                if key == open { placed.append(item.photo); if item.isPlacedByHand { byHand.insert(photo.id) } }
            }
            let works = WorksSorter(outings: mine, links: links).sort(allWorks, originals: Self.all(homes, chosen: chosenOf))
            let unfinished = Self.unfinished(Self.shown(homes, chosen: chosenOf), works, decided: decidedAll)
            return (placed: placed, byHand: byHand, counts: counts, unfinished: unfinished, works: works.placed, unplaced: UnplacedPhotos(without, works: works.unplaced, outings: mine, today: today))
        }.value
        var placed = sorted.placed, counts = originalCounts.filter { $0.key.personID != person }.merging(sorted.counts) { $1 }
        let workCounts = workCounts.filter { $0.key.personID != person }.merging(sorted.works.mapValues(\.count)) { $1 }
        let fromFolders = chosenOf.first { $0.key == outing.id }?.photos ?? []
        placed = (placed + fromFolders).sorted { ($0.capturedAt ?? "", $0.subsecond ?? "", $0.path) < ($1.capturedAt ?? "", $1.subsecond ?? "", $1.path) }
        let chosenIDs = Set(fromFolders.map(\.id))
        for (key, photos) in chosenOf { counts[key, default: 0] += photos.count }
        // Photos put here by hand may be of other days, and so are the decisions of theirs.
        let dates = Set(placed.compactMap(\.date)).union([outing.date]).sorted()
        var decisions: [OriginalIdentity: [OriginalDecision]] = [:]
        if let library {
            for date in dates {
                decisions.merge((try? await library.originalDecisions(personID: person, date: date)) ?? [:]) { a, _ in a }
            }
        }
        let labels = identifier?.package.labels ?? [], version = modelVersion
        let theirs = sorted.works[outing.id] ?? []
        // Finished photos nobody has named are looked at like originals.
        var workPhotos: [UUID: OriginalPhoto] = [:], workFiles: [String: URL] = [:]
        for work in theirs where !work.isNamed {
            // One whose folder is not there now waits all the same, as an original does.
            let file = try? await library?.originalPhotoURL(id: work.photoID), photo = OriginalPhoto(work: work, file: file)
            workPhotos[work.photoID] = photo; workFiles[photo.id] = file
        }
        let current = await self.readings(placed + workPhotos.values, model: version, chosenIDs: chosenIDs, root: originalsRoot)
        let earlier = await self.readings((placed + workPhotos.values).filter { current[$0.id] == nil }, model: version, chosenIDs: chosenIDs, root: originalsRoot, earlier: true)
        let readings = current.merging(earlier) { a, _ in a }
        let known = outing.regionCode == nil ? nil : await regions.cached(outing.regionCode!)
        let codes = known == nil ? [] : (try? await app.workspace.library().currentEBirdSpeciesCodes()) ?? []
        let list = known?.including(labels: labels, currentSpecies: codes)
        let photos = placed, decided = decisions, unnamed = workPhotos
        let worksByHand = theirs.isEmpty ? [] : ((try? await library?.worksPlacedByHand()) ?? []).intersection(theirs.map(\.photoID))
        let result = await Task.detached(priority: .userInitiated) { OutingReview.build(species: outing.species, photos: photos, readings: readings, labels: labels, region: list, works: theirs, workPhotos: unnamed, decisions: decided) }.value
        let disk = Self.disk
        let files = Dictionary(placed.compactMap { photo -> (URL, String)? in
            let url = chosenIDs.contains(photo.id) ? disk.appendingPathComponent(photo.path) : originalsRoot?.appendingPathComponent(photo.path)
            return url.map { ($0, photo.id) }
        }, uniquingKeysWith: { a, _ in a })
        var marks = await Task.detached(priority: .userInitiated) {
            // Rejects written by earlier versions as a rating of -1 read as rejects; opening an outing writes nothing.
            let byURL = XMPRating.marks(for: Array(files.keys)).mapValues(\.meaning)
            return Dictionary(byURL.compactMap { url, mark in files[url].map { ($0, mark) } }, uniquingKeysWith: { a, _ in a })
        }.value
        if placed.contains(where: Self.marksInApp) {
            let kept = (try? await app.workspace.library().originalMarks(personID: person)) ?? [:]
            for photo in placed where Self.marksInApp(photo) { marks[photo.id] = kept[OriginalNoteKey(photo)] }
        }
        return OutingRead(everything: everything, placed: placed, chosenIDs: chosenIDs, counts: counts, byHand: sorted.byHand, workCounts: workCounts, unfinished: sorted.unfinished, worksByHand: worksByHand, unplaced: sorted.unplaced, readings: readings,
                          outdated: Set(earlier.keys), decisions: decisions, region: known, review: result, marks: marks, labels: labels, workFiles: workFiles)
    }

    /// How far an outing has got, as the home page's card says it: read from its originals like opening it, but of the outings page
    /// only the list learns what is not identified yet, and nothing starts (identifying and stars start when it is opened).
    struct Progress: Equatable {
        let outing: OutingKey
        let hasOriginalsSource: Bool
        let photos: Int
        let open: Int
        /// Finished photos without an original here; `open` counts those nobody has named.
        let loneWorks: Int
    }
    func progress(of outing: Outing) async -> Progress? {
        guard let app else { return nil }
        loadModel()
        let person = outing.id.personID, root = savedRoot(person), bound = allFolders(person), mineFolders = folders(for: outing.id, in: bound) ?? []
        // A folder never looked through is looked through now, as opening the outing would: no photos known is not none.
        if let root, await cache(root).awaitsReading { _ = try? await cache(root).rescan(joining: true) }
        let made = decisionsMade, read = await gather(outing, root: root, bound: bound, app: app)
        // Every outing's photos were gone through for this one: the card has the earlier ones to go to before the outings page was
        // opened. What was decided meanwhile has been read since.
        if made == decisionsMade, loadedPerson == person { change(\.unfinished, read.unfinished) }
        let open = read.review.openGroups.reduce(0) { $0 + $1.photos.count }
        return Progress(outing: outing.id, hasOriginalsSource: root != nil || !mineFolders.isEmpty, photos: read.placed.count, open: open,
                        loneWorks: read.review.loneWorks.count)
    }

    static let bannerSlot = "banner"
    /// A species' part of the key: eBird's code, which stays when it goes from the photos' side to the checklist's.
    static func coverSlot(_ row: OutingSpeciesRow) -> String { row.label?.ebirdCode ?? row.species?.ebirdCode ?? row.decidedTaxon?.scientificName ?? row.species?.scientificName ?? row.id }
    private func coverKeys(_ outing: Outing) -> [OutingKey] { [outing.id] + listKeys(outing.id).filter { $0 != outing.id } }
    private func loadCovers(_ outing: Outing) async {
        guard let library = try? await app?.workspace.library(), let found = try? await library.outingCoverChoices(coverKeys(outing)), selectedID == outing.id else { return }
        coverChoices = found
        guard !found.isEmpty else { change(\.covers, [:]); return }
        let works = (review?.workIDs ?? []).union(loneWorks.map(\.photoID)), wanted = Set(found.values.compactMap { if case .original(let key) = $0.picture { key } else { nil } })
        var shots: [String: OriginalPhoto] = [:]
        if !wanted.isEmpty { for photo in photos { let key = OriginalNoteKey(photo).text; if wanted.contains(key) { shots[key] = photo } } }
        let files = shots.compactMapValues { url($0) }, chosen = found
        let cuts = await Task.detached(priority: .userInitiated) {
            chosen.compactMapValues { choice -> CoverCrop? in
                guard case .original(let key) = choice.picture, let file = files[key] else { return choice.crop }
                return choice.crop?.standing(in: file)
            }
        }.value
        guard selectedID == outing.id else { return }
        // One no longer among this outing's photos leaves the choice to the app again.
        change(\.covers, Dictionary(uniqueKeysWithValues: found.compactMap { slot, choice -> (String, Cover)? in
            switch choice.picture {
            case .work(let id): return works.contains(id) ? (slot, .work(id, cuts[slot])) : nil
            case .original(let key): return shots[key].map { (slot, .original($0, cuts[slot])) }
            }
        }))
    }
    func setCover(_ choice: CoverChoice?, slot: String, of outing: Outing) async {
        guard let library = try? await app?.workspace.library() else { return }
        do { try await library.setOutingCoverChoice(choice, outing: coverKeys(outing), slot: slot); app?.personalLifeDex.tookOutingCover(choice, outing: outing.id, slot: slot); await app?.personalLifeDex.readChosenWorks(store: library) } catch { deskError = app?.describe(error) }
        await loadCovers(outing)
    }
    /// One of its covers was chosen on a species' page.
    func coverChanged(_ id: OutingKey) async { if let outing = selected, outing.id == id { await loadCovers(outing) } }

    /// Rebuilds the open outing from cached facts. No photo is opened here.
    func loadDetail() async {
        guard let outing = selected, let app else { return }
        let person = outing.id.personID
        change(\.originalsRoot, savedRoot(person))
        loadModel()
        let bound = allFolders(person), mineFolders = folders(for: outing.id, in: bound) ?? []
        change(\.outingFolders, mineFolders)
        // "正在读取原片…" only says something while there is nothing on show yet.
        if hasNoPhotos { change(\.readingDetail, true) }
        defer { if selectedID == outing.id { change(\.readingDetail, false) } }
        // Asked before reading: a first look through the folder that ends while the outing is being put together left an empty
        // list that seemed to be the answer.
        let wasRead = if let root = originalsRoot { await cache(root).wasRead } else { true }
        var seen = originalsSeen
        let from = stamp
        var read = await gather(outing, root: originalsRoot, bound: bound, app: app)
        // New originals were found meanwhile: read again, or the older list would stay on show.
        while seen != originalsSeen { seen = originalsSeen; read = await gather(outing, root: originalsRoot, bound: bound, app: app) }
        // Asked of the cache, not remembered here: a first read left behind by opening another outing is still under way, and
        // until it ends an empty list is no answer.
        var neverRead = false, stopped = false
        if let root = originalsRoot, read.everything.isEmpty, !unreadableRoots.contains(root) { stopped = await cache(root).wasStopped; neverRead = !wasRead && !stopped }
        guard selectedID == outing.id else { return }
        change(\.readingStopped, stopped)
        if let root = originalsRoot, !isWorking {
            let stale = staleRoots.remove(root.standardizedFileURL.path) != nil
            if neverRead || stale { readingDetail = false; rescan(joining: !stale); return }
        }
        if selectedID == outing.id { change(\.readDetailID, outing.id); readStamp = from }
        let placed = read.placed, counts = read.counts, readings = read.readings
        let decisions = read.decisions, known = read.region, marks = read.marks, labels = read.labels
        // While photos are being identified the cards stay where they are; once that ends they go by their numbers again.
        let result = identifying ? review.map(read.review.keepingOrder) ?? read.review : read.review
        chosenIDs = read.chosenIDs
        // One named since stays on show at the desk.
        workFiles.merge(read.workFiles) { $1 }
        openWorks = (result.rows.flatMap(\.groups) + result.undecided + result.notBirds).filter(\.isWork).flatMap(\.photos)
        // Birds only: a photo gets a suggestion when its own reading sees a bird there (whatever the species), so open
        // water, a splash or a bird already under the surface is left unrated, as are groups set aside as not birds.
        let notBirds = Set(result.notBirds.flatMap(\.photos).map(\.id))
        let finished = Set(openWorks.map(\.id))
        let areas = result.identifications.filter { id, reading in
            guard !finished.contains(id), !notBirds.contains(id), reading.birdConfidence >= 0.05 else { return false }
            if case .probablyNotBird = reading.presence { return false }
            return true
        }.mapValues(\.measured)
        let measured = await qualities(placed, areas: areas), ignored = await ignoredMismatches(person)
        guard selectedID == outing.id else { return }
        qualities = measured.compactMapValues { $0 }
        let groups = OutingPlacer.bursts(placed).map { $0.map(\.id) }
        if groups != bursts { bursts = groups }
        change(\.autoStars, AutoRating.stars(qualities, bursts: bursts))
        change(\.ratings, marks.compactMapValues { $0.rating.flatMap { $0 > 0 ? $0 : nil } })
        change(\.flags, marks.compactMapValues(\.flag))
        change(\.originalCounts, counts); change(\.workCounts, read.workCounts); change(\.unfinished, read.unfinished); change(\.placedByHand, read.byHand); change(\.worksByHand, read.worksByHand); self.decisions = decisions
        UnplacedStatus.shared.set(read.unplaced, person: person, outings: outings.filter { $0.id.personID == person })
        change(\.pointedPhotos, Set(readings.filter { $0.value.isPointed }.map(\.key))); change(\.photos, placed)
        change(\.review, result); change(\.region, known); readClocks(outing, ignored: ignored)
        if let desk, let groups = Self.identified(desk.groups, by: result, pointed: pointedPhotos) { self.desk?.groups = groups }
        await loadCovers(outing)
        unmeasured = Set(areas.keys.filter { measured[$0] == nil }); change(\.starsPending, unmeasured.subtracting(gone).count)
        // One read in an earlier way is read again while it waits for its name; decided, it is left as it is.
        settled = Set(placed.filter { read.outdated.contains($0.id) && OriginalIdentity($0).flatMap { decisions[$0] }?.isEmpty == false }.map(\.id))
        let unread = Set((placed + openWorks).filter { readings[$0.id] == nil || read.outdated.contains($0.id) && !settled.contains($0.id) }.map(\.id))
        change(\.unreadCount, unread.count)
        await lookForMissing()
        guard selectedID == outing.id else { return }
        // Photos that are not there cannot be looked at: read as having no bird, they would keep that answer for good.
        if !processingPaused, !missing.contains(where: \.holdsOriginals), autoProcess || processingRequested {
            if !unread.isEmpty, identifier != nil, !identifyAttempted || !unread.isSubset(of: attempted), !isWorking { identifyAttempted = true; attempted = unread; identify() }
            else if starsPending > 0 { measureStars(areas) }
        }
        if !placed.isEmpty, !labels.isEmpty { await refreshRegion(outing) }
    }

    /// Groups without a candidate take what their photos were read as, each in the place it has: those put together for picking, those
    /// decided before, and those of a desk opened while the photos were still being identified, as it is right after they were added.
    /// Nil when there is nothing for any. Where a person pointed at the bird, that reading alone counts. A burst with some photos decided
    /// and some left out of that is confirmed whole, so its candidates are those of all its photos, not of the ones left out.
    nonisolated static func identified(_ groups: [OriginalGroup], by review: OutingReview, pointed: Set<String> = []) -> [OriginalGroup]? {
        guard groups.contains(where: \.candidates.isEmpty) else { return nil }
        let found = Dictionary(review.openGroups.filter { !$0.candidates.isEmpty }.flatMap { group in group.photos.map { ($0.id, group) } }, uniquingKeysWith: { a, _ in a })
        var groups = groups, changed = false
        for index in groups.indices where groups[index].candidates.isEmpty {
            let old = groups[index]
            if old.decision == nil, let new = found[old.photos[0].id], old.photos.allSatisfy({ found[$0.id]?.id == new.id }) {
                let shows = old.photos.contains { $0.id == new.cover.id }
                groups[index] = OriginalGroup(photos: old.photos, cover: shows ? new.cover : old.cover, coverRegion: shows ? new.coverRegion : old.coverRegion, candidates: new.candidates, decision: nil, leftOut: old.leftOut)
            } else {
                let shown = old.photos.filter { pointed.contains($0.id) }, candidates = review.candidates(of: shown.isEmpty ? old.photos : shown)
                if candidates.isEmpty { continue }
                groups[index] = OriginalGroup(photos: old.photos, cover: old.cover, coverRegion: old.coverRegion, candidates: candidates, decision: old.decision, leftOut: old.leftOut)
            }
            changed = true
        }
        return changed ? groups : nil
    }
    /// Whether this group's photos are still to be looked at by the identifier, which is under way.
    func awaitsCandidates(_ group: OriginalGroup) -> Bool { identifying && group.candidates.isEmpty && group.photos.contains { review?.identifications[$0.id] == nil } }

    /// With the photos, so that what is said of their times is there when they are.
    private func readClocks(_ outing: Outing, ignored: Set<String>) {
        guard !photos.isEmpty else { change(\.clocks, Clocks()); return }
        var mismatch = ClockMismatch.find(in: outing, originals: photos, works: loneWorks, url: url)
        if mismatch.map({ ignored.contains($0.checklist) }) == true { mismatch = nil }
        change(\.clocks, Clocks(cameras: CameraTimes.of(photos, url: url), mismatch: mismatch))
    }
    private func ignoredMismatches(_ person: UUID) async -> Set<String> { (try? await app?.workspace.library().dismissedClockMismatches(personID: person)) ?? [] }
    /// The open outing's photos and checklist are left hours apart, or (undone) asked about again.
    func ignoreMismatch(_ ignored: Bool = true, of outing: OutingKey, undoManager: UndoManager?) async {
        guard let library = try? await app?.workspace.library(), var all = try? await library.dismissedClockMismatches(personID: outing.personID) else { return }
        if ignored { all.insert(outing.checklist) } else { all.remove(outing.checklist) }
        guard (try? await library.setDismissedClockMismatches(all, personID: outing.personID)) != nil else { return }
        undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in await target.ignoreMismatch(!ignored, of: outing, undoManager: undoManager) } }
        undoManager?.setActionName(L("忽略时间差"))
        if let open = selected, open.id == outing { readClocks(open, ignored: all) }
    }

    /// Measures the birds not yet measured, a few at a time, in the background. Reading the photos is all it does.
    private func measureStars(_ areas: [String: CGRect]) {
        guard !isWorking, let outing = selected else { return }
        ScrollActivity.start()
        // Below the interface's priority, so scrolling keeps the processor while the outing is being processed.
        task = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            let known = await self.qualities(self.photos, areas: areas)
            let waiting = self.photos.filter { areas[$0.id] != nil && known[$0.id] == nil && !self.gone.contains($0.id) }
            guard !waiting.isEmpty, !Task.isCancelled, self.work == nil, !self.processingPaused else { return }
            self.measuringStars = true; self.work = Work(title: L("正在自动评星…"), done: 0, total: waiting.count)
            var done = 0
            let files = Dictionary(waiting.compactMap { photo in self.url(photo).map { (photo.id, $0) } }, uniquingKeysWith: { a, _ in a })
            await withTaskGroup(of: (OriginalPhoto, BirdPhotoQuality?, Bool).self) { group in
                var next = waiting.makeIterator()
                func start() -> Bool {
                    guard let photo = next.next(), let area = areas[photo.id], let url = files[photo.id] else { return false }
                    group.addTask(priority: .utility) {
                        let quality = autoreleasepool { BirdPhotoQuality.measure(url, area: area) }
                        return (photo, quality, quality != nil || FileManager.default.fileExists(atPath: url.path))
                    }
                    return true
                }
                for _ in 0..<4 { _ = start() }
                while let (photo, quality, isThere) = await group.next() {
                    if Task.isCancelled { group.cancelAll(); break }
                    // "No bird to judge" is kept, so it is only said of a photo that was there to be looked at.
                    if isThere { await self.cache(for: photo)?.record(quality, area: areas[photo.id]!, for: photo) } else { self.gone.insert(photo.id) }
                    done += 1
                    if done % 10 == 0 { self.work?.done = done }
                    if done % 200 == 0 { for cache in self.usedCaches { try? await cache.save() } }
                    // The next photo waits while the person scrolls; the ones already measuring finish.
                    await ScrollActivity.waitUntilStill()
                    _ = start()
                }
            }
            for cache in self.usedCaches { try? await cache.save() }
            guard !Task.isCancelled else { return }
            self.measuringStars = false
            self.completedRuns += 1
            self.work = nil
            if self.selectedID == outing.id { await self.loadDetail() }
        }
    }

    /// Asks eBird for the province list at most once per visit. The page works without it.
    private func refreshRegion(_ outing: Outing) async {
        guard let code = outing.regionCode else { regionHelp = .none; regionMessage = outing.fromPhotos != nil ? nil : L("此清单没有地区信息，候选不按地区筛选。"); return }
        if await regions.isFresh(code) { change(\.regionMessage, nil); return }
        let offline = (try? await app?.workspace.library().taxonomySyncSettings().offlineOnly) ?? false
        let key = offline ? nil : EBirdKeychain.read()
        if key == nil {
            let place = OutingRegions.name(code: code)
            regionHelp = offline ? .settings : .key
            regionMessage = region == nil ? (offline ? L("已设为离线使用，尚无\(place)的地区名录。") : L("填写 eBird API 密钥后，候选将按\(place)的地区名录筛选。")) : nil; return
        }
        guard regionAttempts.insert(code).inserted else { return }
        do {
            let fresh = try await regions.region(code, key: key)
            guard selectedID == outing.id else { return }
            regionMessage = nil
            if fresh != region { await loadDetail() }
        } catch {
            guard selectedID == outing.id else { return }
            regionHelp = .retry
            if region == nil { regionMessage = (error as? EBirdRegionError)?.errorDescription ?? L("无法取得地区名录：") + error.localizedDescription }
        }
    }

    /// eBird's names folded and read in pinyin for the search fields, away from the main thread: a third of a second, once.
    private func prepareNames() {
        let labels = labels, common = commonNames
        guard !labels.isEmpty, !common.isEmpty else { return }
        Task.detached(priority: .utility) { _ = BirdNameIndex.shared.entries(labels, common: common) }
    }

    func loadNames(_ language: NameLanguage) async {
        guard namesLanguage != language else { return }
        namesLanguage = language
        let saved = await nameStore.cached(language)
        if language == .english, saved.isEmpty { loadModel() }
        // eBird's list in English is not fetched here: until the atlas has, the names the identifier knows its species by are the same.
        commonNames = language == .english && saved.isEmpty ? Dictionary(labels.map { ($0.ebirdCode, $0.englishName) }, uniquingKeysWith: { a, _ in a }) : saved
        let offline = (try? await app?.workspace.library().taxonomySyncSettings().offlineOnly) ?? true
        guard language != .english, !offline else { return }
        guard let fresh = try? await nameStore.names(language) else { namesLanguage = nil; return }
        if namesLanguage == language { commonNames = fresh }
    }

    /// Called when Settings closes, so a newly entered key is used right away.
    func retryRegion() { regionAttempts = []; regionMessage = nil; Task { await loadDetail() } }

    // MARK: originals

    /// Said in red at the head of the open outing.
    func report(_ message: String) { error = message }
    /// Called when Settings may have changed a person's originals folder: the open outing reads the new one.
    func originalsChanged() {
        guard let outing = selected else { return }
        let root = savedRoot(outing.id.personID)
        guard root != originalsRoot else { return }
        cancel(); originalsRoot = root
        // The pictures that were missing are looked for in the new folder: the desk leads to 设置 for that, and stayed black on the way back.
        PhotoContents.shared.disksChanged()
        if let root { unreadableRoots.remove(root); rescan() } else { Task { await loadDetail() } }
    }
    /// Photos were just copied into an originals folder: it is read again the next time it is needed, and now if open.
    func originalsAdded(to root: URL) {
        let path = root.standardizedFileURL.path
        if originalsRoot?.standardizedFileURL.path == path, !isWorking { rescan() } else { staleRoots.insert(path) }
    }
    /// Looks through the originals folders for photos added, changed or deleted in Finder, without a word unless there are
    /// any: when the library opens and when the app comes to the front. Files already known are not opened again. A folder
    /// never read is left to the first outing opened, which reads it with its progress on show.
    func lookForOriginals(library: UUID, people: [UUID]) async {
        originalsLookedAt = Date()
        var changed: Set<URL> = []
        for person in people {
            guard let path = UserDefaults.standard.string(forKey: Self.originalsKey(library: library, person: person)) else { continue }
            let root = URL(fileURLWithPath: path, isDirectory: true), cache = cache(root)
            if await !cache.wasRead, await cache.photos().isEmpty { continue }
            if await cache.look() { changed.insert(root.standardizedFileURL) }
        }
        guard !changed.isEmpty else { return }
        originalsSeen += 1
        guard loadedLibrary == library, let root = originalsRoot, changed.contains(root.standardizedFileURL), readDetailID == selectedID else { return }
        // New photos are identified and given suggested stars like the rest. A run under way shows them when it ends.
        identifyAttempted = false
        if !isWorking { await loadDetail() }
    }
    /// Whether the open outing's folders are there, looked at away from the main thread (a disk may take its time to answer).
    private func lookForMissing() async {
        guard let outing = selected else { return }
        var folders = outingFolders.map { (kind: MissingFolder.Kind.chosen, url: URL(fileURLWithPath: $0.path, isDirectory: true)) }
        if let root = originalsRoot, folders.isEmpty || photos.contains(where: { !chosenIDs.contains($0.id) }) { folders.insert((.originals, root), at: 0) }
        if workCounts[outing.id, default: 0] > 0, let works = app?.worksFolder(outing.id.personID) { folders.append((.works, works)) }
        let list = folders, found = await Task.detached(priority: .userInitiated) { MissingFolder.among(list) }.value
        if selectedID == outing.id { change(\.missing, found) }
    }
    /// The file of this photo is in a folder that is not there.
    func isAway(_ photo: OriginalPhoto) -> Bool { missing.contains { $0.kinds.contains(photo.workID != nil ? .works : chosenIDs.contains(photo.id) ? .chosen : .originals) } }
    /// A disk was connected or taken away, or the app came to the front after something was moved in Finder: pictures that
    /// were missing are read again, and what was waiting for them goes on.
    func foldersMayHaveChanged() async {
        let before = missing
        await lookForMissing()
        guard missing != before else { return }
        if missing.contains(where: \.holdsOriginals), isWorking { cancel() }
        unreadableRoots = []; gone = []; identifyAttempted = false; error = nil
        PhotoContents.shared.disksChanged()
        if !isWorking { await loadDetail() }
    }
    /// Shows a chosen folder in Finder.
    func reveal(_ folder: OutingFolder) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.path, isDirectory: true)]) }

    /// Reads the originals folder and this outing's chosen folders again; `joining`, a first reading already under way will do.
    func rescan(joining: Bool = false) {
        guard originalsRoot != nil || !outingFolders.isEmpty, !isWorking else { return }
        let cache = originalsRoot.map(cache), chosen = chosen, folders = outingFolders.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
        // Photos found by this scan are identified and given suggested stars like the rest.
        identifyAttempted = false; gone = []
        work = Work(title: L("正在读取原片信息…"), done: 0, total: nil); error = nil; readingStopped = false
        task = Task { [weak self] in
            do {
                if let cache { _ = try await cache.rescan(joining: joining) { count in Task { @MainActor in if self?.work != nil, self?.isProcessing == false { self?.work?.done = count } } } }
                if !folders.isEmpty { try await chosen.rescan(folders: folders) }
                // Stopped, or left for another outing: whatever runs now keeps its place; with nothing running, what was read shows.
                if Task.isCancelled { if let self, self.work == nil { await self.loadDetail() }; return }
                // Free before reloading, so processing can start on what the scan found.
                self?.completedRuns += 1
                self?.work = nil; self?.task = nil
                await self?.loadDetail()
            } catch is CancellationError { return }
            catch {
                if let root = cache?.root { self?.unreadableRoots.insert(root) }
                guard !Task.isCancelled else { return }
                // A folder that is not there is said by `missing`, with what to do about it.
                let folder = cache?.root ?? folders.first
                if folder.map({ FileManager.default.fileExists(atPath: $0.path) }) ?? true { self?.error = (folder == nil ? "" : L("原片文件夹无法读取：")) + error.localizedDescription }
                self?.work = nil
                // What was read before stays on show.
                await self?.loadDetail()
            }
        }
    }

    /// Adds folders to this outing by hand. When a folder also holds other days, the person says whether to take those too.
    func chooseFolders() async {
        guard let outing = selected, !isWorking else { return }
        let panel = NSOpenPanel()
        panel.title = L("为本次出行指定原片文件夹")
        panel.message = L("其中的照片均计入本次出行。")
        panel.prompt = L("指定")
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        guard await panel.begin() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls.map(\.standardizedFileURL)
        work = Work(title: L("正在读取文件夹…"), done: 0, total: nil); error = nil
        defer { work = nil }
        let found: [OriginalPhoto]
        do { found = try await chosen.rescan(folders: urls) } catch { self.error = L("文件夹无法读取：") + error.localizedDescription; return }
        guard !found.isEmpty else { self.error = L("所选文件夹中没有原片。"); return }
        let day = found.filter { $0.date == outing.date }.count, others = found.count - day
        let label = Self.dayLabel(outing.date)
        // The first folder replaces the automatic placement, so say what leaves the outing.
        let leaving = outingFolders.isEmpty ? photos.count : 0
        let note = leaving > 0 ? L("指定后仅读取所选文件夹，自动归入的 \(leaving) 张不再计入本次出行。移除所选文件夹即可恢复。") : ""
        var onlyDay = false
        if others > 0 {
            let alert = NSAlert.atlas()
            if day > 0 {
                alert.messageText = L("其中 \(day) 张拍摄于 \(label)，另有 \(others) 张为其他日期。")
                alert.informativeText = ([L("若相机时间不准确，请选择“全部”。"), note].filter { !$0.isEmpty }).joined(separator: "\n\n")
                alert.addButton(withTitle: L("仅取 \(label) 的 \(day) 张")); alert.addButton(withTitle: L("全部 \(found.count) 张")); alert.addButton(withTitle: L("取消"))
                switch alert.runModal() { case .alertFirstButtonReturn: onlyDay = true; case .alertSecondButtonReturn: onlyDay = false; default: return }
            } else {
                alert.messageText = L("其中没有 \(label) 拍摄的照片（共 \(found.count) 张）。")
                alert.informativeText = ([L("相机时间可能不准确。是否全部计入本次出行？"), note].filter { !$0.isEmpty }).joined(separator: "\n\n")
                alert.addButton(withTitle: L("全部计入")); alert.addButton(withTitle: L("取消"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
        } else if leaving > 0 {
            let alert = NSAlert.atlas()
            alert.messageText = L("仅读取所选文件夹？")
            alert.informativeText = L("自动归入的 \(leaving) 张不再计入本次出行，移除所选文件夹即可恢复。鉴定结果和星级不变。")
            alert.addButton(withTitle: L("指定")); alert.addButton(withTitle: L("取消"))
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

    private var modelVersion: String { identifier.map { $0.package.manifest.weightsSHA256 + "|" + BirdIdentifier.look } ?? "" }

    /// Where to look, in order: a folder named at launch (tests), one chosen by hand (another model), then the model built
    /// into the app, so a fresh install identifies birds without choosing anything.
    private static func modelDirectories() -> [URL] {
        var result: [URL] = []
        if let path = ProcessInfo.processInfo.environment["LINNET_BIRD_MODEL"], path.hasPrefix("/") { result.append(URL(fileURLWithPath: path, isDirectory: true)) }
        if let path = UserDefaults.standard.string(forKey: "outings.birdModel") { result.append(URL(fileURLWithPath: path, isDirectory: true)) }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("BirdTrace", isDirectory: true) { result.append(bundled) }
        return result
    }

    private func loadModel() {
        guard identifier == nil else { return }
        for directory in Self.modelDirectories() {
            if let package = try? BirdModelPackage(directory: directory), let value = try? BirdIdentifier(package: package) { identifier = value; modelMessage = nil; prepareNames(); return }
        }
        modelMessage = L("未安装识鸟模型，无法自动识别。")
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
        panel.title = L("选择识鸟模型文件夹"); panel.message = L("选择包含 BirdTrace.mlmodelc、species.json 和 manifest.json 的文件夹。")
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
        let version = modelVersion, all = (photos + openWorks).filter { !settled.contains($0.id) }, caches = usedCaches
        // Where each photo lives and is kept, fixed now: a reload while reading must not move them.
        let places = Dictionary(all.compactMap { photo in url(photo).flatMap { file in cache(for: photo).map { (photo.id, (file, $0)) } } }, uniquingKeysWith: { a, _ in a })
        // How many are left is known a moment later; until then the outing's own count stands.
        work = Work(title: L("正在识别…"), done: 0, total: nil); error = nil; identifying = true
        ScrollActivity.start()
        task = Task(priority: .utility) { [weak self] in
            guard let known = await self?.readings(all, model: version), !Task.isCancelled else { return }
            let waiting = all.filter { known[$0.id] == nil && places[$0.id] != nil }
            self?.work = Work(title: L("正在识别…"), done: 0, total: waiting.count)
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
                // The first few soon: right after photos were added somebody waits for them on the desk.
                if index == 19 || index % 100 == 99 { for cache in caches { try? await cache.save() }; if self?.selectedID == outing.id { await self?.loadDetail() } }
            }
            for cache in caches { try? await cache.save() }
            // Before anything is said to have ended: a disk may take its time, and the run stood there as the reading of a folder.
            if !Task.isCancelled { await self?.lookForMissing() }
            // A stopped run keeps what it finished, but a newer run owns the progress display.
            if !Task.isCancelled {
                self?.identifying = false
                if failed > 0, self?.missing.isEmpty == true { self?.error = L("有 \(failed) 张原片无法读取，已跳过。") }
                self?.completedRuns += 1
                self?.work = nil
            }
            if self?.selectedID == outing.id { await self?.loadDetail() }
        }
    }

    // MARK: decisions

    func openDesk(_ title: String, namesSpecies: Bool = false, reach: Reach = .part, groups: [OriginalGroup], at index: Int = 0, mode: DeskMode = .identify) {
        guard !groups.isEmpty else { return }
        deskMessage = nil; deskError = nil
        let groups = review.flatMap { Self.identified(groups, by: $0, pointed: pointedPhotos) } ?? groups
        let isFiltered = filtering && groups.allSatisfy { $0.photos.allSatisfy(meetsStars) }
        desk = Desk(title: title, namesSpecies: namesSpecies, reach: reach, mode: mode, isFiltered: isFiltered, groups: groups, index: min(max(0, index), groups.count - 1))
    }
    /// What the bursts being picked from were cut down to: the picks, or the stars asked for on the outing page. Nothing for whole bursts.
    var deskShowsOnly: String? {
        guard let desk, desk.mode == .pick else { return nil }
        if desk.reach == .picks || desk.isFiltered && onlyPicked { return L("留用", as: "count") }
        return desk.isFiltered ? filterTitle : nil
    }
    func closeDesk() { desk = nil; deskMessage = nil; deskError = nil }
    /// Switching after the last burst starts the queue again from the top, so confirming a batch and then picking it works.
    /// The queue can hold a burst twice once part of it was confirmed (the rest is put back after it); picking needs each photo once.
    func setDeskMode(_ mode: DeskMode) {
        guard var current = desk else { return }
        current.mode = mode; deskMessage = nil; deskError = nil
        // Only originals are picked from.
        if mode == .pick, current.groups.contains(where: \.isWork) {
            let here = current.index
            current.index = current.groups.prefix(here).filter { !$0.isWork }.count; current.groups.removeAll(where: \.isWork)
        }
        if current.group == nil || mode == .pick {
            var seen = Set<String>(), groups: [OriginalGroup] = []
            for group in current.groups {
                let photos = group.photos.filter { seen.insert($0.id).inserted }
                if photos.isEmpty { continue }
                groups.append(photos.count == group.photos.count ? group : OriginalGroup(photos: photos, cover: photos.contains { $0.id == group.cover.id } ? group.cover : photos[0],
                                                                                      coverRegion: photos.contains { $0.id == group.cover.id } ? group.coverRegion : nil, candidates: group.candidates, decision: group.decision, leftOut: group.leftOut))
            }
            let wasFinished = current.group == nil
            let position = current.group.flatMap { now in groups.firstIndex { $0.photos.contains(where: { $0.id == now.photos[0].id }) } }
            current.groups = groups
            current.index = wasFinished ? 0 : min(position ?? current.index, max(0, groups.count - 1))
        }
        desk = current
    }

    // MARK: stars

    /// Looked through for picking: one photo with stars or a flag is enough, the same count as "选片 22 / 141 组".
    func isPicked(_ group: OriginalGroup) -> Bool { (group.photos + group.leftOut).contains { ratings[$0.id] != nil || flags[$0.id] != nil } }
    func rating(of photo: OriginalPhoto?) -> Int? { photo.flatMap { ratings[$0.id] } }
    func flag(of photo: OriginalPhoto?) -> XMPFlag? { photo.flatMap { flags[$0.id] } }
    func autoStars(of photo: OriginalPhoto?) -> Int? { photo.flatMap { autoStars[$0.id] } }
    func awaitsStars(_ photo: OriginalPhoto) -> Bool { unmeasured.contains(photo.id) || review?.identifications[photo.id] == nil }
    func autoReason(of photo: OriginalPhoto?) -> AutoRating.Reason? {
        guard let photo, let stars = autoStars[photo.id], let quality = qualities[photo.id] else { return nil }
        return AutoRating.reason(quality, stars: stars)
    }
    /// Picking is skimming, not rating every frame: a burst counts as looked at once any photo in it has stars or a flag.
    /// Bursts still waiting for a species, in the order the desk takes them.
    var openGroups: [OriginalGroup] {
        if let openGroupsCache { return openGroupsCache }
        let value = review?.openGroups ?? []
        openGroupsCache = value
        return value
    }
    /// The same without what was just confirmed, which is not to be counted as waiting, nor gone through again.
    var waitingGroups: [OriginalGroup] { justDecided.isEmpty ? openGroups : cut(openGroups) { !justDecided.contains($0.id) } }
    /// Where identifying goes on once the open outing is done: the nearest earlier one with something left, and with none earlier the newest.
    var nextUnfinished: Outing? { selectedID.flatMap { Self.unfinished(after: $0, in: outings, unfinished: unfinished) } }
    nonisolated static func unfinished(after key: OutingKey, in outings: [Outing], unfinished: Set<OutingKey>) -> Outing? {
        let place = outings.firstIndex { $0.id == key } ?? 0, waits = { (outing: Outing) in outing.id != key && unfinished.contains(outing.id) }
        return outings[place...].first(where: waits) ?? outings[..<place].first(where: waits)
    }
    /// Every photo of the open outing has its species, finished ones without an original too: the outing is done.
    var isIdentified: Bool { review != nil && waitingGroups.isEmpty }
    /// Whether every burst under this species is confirmed. False while any waits, and when confirming failed.
    func isConfirmed(_ row: OutingSpeciesRow.ID) -> Bool { review?.rows.first { $0.id == row }?.openGroups.isEmpty ?? true }
    /// From the home page, or the desk's last page: once the outing is read, the desk opens on what is left to identify.
    func continueIdentifying() async {
        if review == nil { if let opening, opening.key == selectedID { await opening.task.value } else { await loadDetail() } }
        // It was open before photos were added: as it was read then, nothing may have been left.
        else if readStamp != stamp { await loadDetail() }
        let open = waitingGroups
        if !open.isEmpty { openDesk(L("待鉴定"), groups: open) }
    }
    var pickProgress: (looked: Int, total: Int, picked: Int) {
        if let pickCache { return pickCache }
        let looked = bursts.filter { burst in burst.contains { ratings[$0] != nil || flags[$0] != nil } }.count
        let value = (looked, bursts.count, flags.values.filter { $0 == .picked }.count)
        pickCache = value
        return value
    }
    /// The same of these bursts alone.
    func pickProgress(of groups: [OriginalGroup]) -> (looked: Int, total: Int, picked: Int) {
        (groups.filter(isPicked).count, groups.count, groups.flatMap(\.photos).filter { flags[$0.id] == .picked }.count)
    }
    /// On from identifying: a species' photos are picked from by themselves; after what was left to identify, the whole outing is.
    func goPicking() { if desk?.namesSpecies == true, deskHoldsOriginals { setDeskMode(.pick) } else { startPicking() } }
    /// Finished photos are identified at the desk, and not picked from.
    var deskHoldsOriginals: Bool { desk?.groups.contains { !$0.isWork } ?? false }
    /// Opens picking where it stopped: the first burst nobody has looked at, which no star filter shows. Once every burst was seen, the
    /// picked photos; without any, those the filter shows, or all of them.
    func startPicking() {
        let all = allGroups, first = all.firstIndex { !isPicked($0) }, picked = first == nil ? cut(all) { flags[$0.id] == .picked } : [], shown = first == nil ? filtered(all) : []
        openDesk(L("待鉴定"), reach: picked.isEmpty ? .outing : .picks, groups: !picked.isEmpty ? picked : shown.isEmpty ? all : shown, at: first ?? 0, mode: .pick)
    }
    /// Unrated photos of the burst that have a suggestion: what adopting the burst would rate.
    func adoptable(_ group: OriginalGroup) -> [OriginalPhoto] { group.photos.filter { ratings[$0.id] == nil && autoStars[$0.id] != nil } }

    /// Writes the suggested stars as the photo's own, while it has none: neither as last read here nor in the file now. Stars
    /// someone gave are replaced by pressing a number only, so pressing ⏎ again after a refusal writes nothing either.
    @discardableResult
    func adopt(_ photo: OriginalPhoto) async -> Bool {
        guard let value = autoStars[photo.id] else { return false }
        guard ratings[photo.id] == nil else { deskMessage = L("\(photo.stem) 已有星级，未采纳"); return false }
        switch await writeRating(photo, value, ifStill: XMPMarks()) {
        case .written(let step): record([step], true)
        case .changedElsewhere: deskMessage = Self.leftAsChanged([photo], L("未采纳")); return false
        case .failed: return false
        }
        deskMessage = L("\(photo.stem)：采纳自动 \(String(repeating: "★", count: value))")
        return true
    }
    /// Adopts the suggestions for the burst's unrated photos only; stars someone already gave are left alone. One undo takes it all back.
    func adoptBurst(_ group: OriginalGroup) async {
        let photos = adoptable(group)
        guard !photos.isEmpty else { deskMessage = L("本组没有未评星的照片"); return }
        var steps: [RatingStep] = [], left: [OriginalPhoto] = []
        for photo in photos {
            switch await writeRating(photo, autoStars[photo.id] ?? 0, ifStill: XMPMarks()) {
            case .written(let step): steps.append(step)
            case .changedElsewhere: left.append(photo)
            case .failed: break
            }
        }
        record(steps, true)
        if deskError == nil { deskMessage = L("已采纳自动星级：\(steps.count) 张") + (left.isEmpty ? "" : " · " + Self.leftAsChanged(left, L("未采纳"))) }
    }
    func meetsStars(_ photo: OriginalPhoto) -> Bool {
        if onlyPicked { return flags[photo.id] == .picked }
        return minimumStars <= 0 || (ratings[photo.id] ?? 0) >= minimumStars
    }
    /// Bursts cut down to the photos with enough stars; bursts left empty disappear.
    func filtered(_ groups: [OriginalGroup]) -> [OriginalGroup] { filtering ? cut(groups, to: meetsStars) : groups }
    private func cut(_ groups: [OriginalGroup], to shows: (OriginalPhoto) -> Bool) -> [OriginalGroup] {
        groups.compactMap { group in
            let kept = group.photos.filter(shows)
            guard !kept.isEmpty else { return nil }
            if kept.count == group.photos.count { return group }
            let cover = kept.contains { $0.id == group.cover.id } ? group.cover : kept.max { (ratings[$0.id] ?? 0) < (ratings[$1.id] ?? 0) } ?? kept[0]
            return OriginalGroup(photos: kept, cover: cover, coverRegion: cover.id == group.cover.id ? group.coverRegion : nil, candidates: group.candidates, decision: group.decision,
                                 leftOut: group.photos.filter { !shows($0) })
        }
    }
    /// Every photo of the outing, burst by burst, whatever its species; and those of them that pass the star filter.
    private var allGroups: [OriginalGroup] {
        OutingPlacer.bursts(photos).map { burst in OriginalGroup(photos: burst, cover: burst[burst.count / 2], coverRegion: nil, candidates: [], decision: nil) }
    }
    var outingGroups: [OriginalGroup] { filtered(allGroups) }
    /// A JPEG's or HEIF's stars and flag are kept in the library: Lightroom keeps them in the picture itself, which the
    /// app leaves as the camera wrote it.
    nonisolated static func marksInApp(_ photo: OriginalPhoto) -> Bool { !OriginalScanner.rawExtensions.contains((photo.path as NSString).pathExtension.lowercased()) }

    /// Writes the stars into the .xmp beside the RAW, the same file Lightroom reads and writes (a JPEG's into the library).
    /// 0 clears.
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
        await writeMarks(photo, failure: L("无法写入星级：")) { try XMPRating.write(value, for: $0, ifStill: expected) } inApp: { try await $0.rateOriginal(photo, personID: $1, value, ifStill: expected) } written: { [self] before in
            ratings[photo.id] = value == 0 ? nil : value
            deskMessage = value > 0 ? L("\(photo.stem)：\(String(repeating: "★", count: value))") : L("\(photo.stem)：已清除星级")
            return .rating(from: before.rating, to: value == 0 ? nil : value)
        }
    }
    private func writeFlag(_ photo: OriginalPhoto, _ flag: XMPFlag?, ifStill expected: XMPMarks? = nil) async -> MarkWrite {
        await writeMarks(photo, failure: L("无法写入旗标：")) { try XMPRating.write(flag: flag, for: $0, ifStill: expected) } inApp: { try await $0.flagOriginal(photo, personID: $1, flag, ifStill: expected) } written: { [self] before in
            flags[photo.id] = flag
            deskMessage = flag == .picked ? L("\(photo.stem)：已留用") : flag == .rejected ? L("\(photo.stem)：已排除") : L("\(photo.stem)：已取消旗标")
            return .flag(from: before.flag, to: flag)
        }
    }
    /// One write to a photo's sidecar (or the library's note of a JPEG), in its turn. What it replaces is what the file held at that moment, not what was
    /// last read here: Lightroom may have changed it since.
    private func writeMarks(_ photo: OriginalPhoto, failure: String, _ write: @escaping @Sendable (URL) throws -> XMPRating.Outcome,
                            inApp note: @escaping @Sendable (LibraryStore, UUID) async throws -> XMPRating.Outcome, written: @escaping @MainActor (XMPMarks) -> RatingStep.Change) async -> MarkWrite {
        guard let url = url(photo), let person = selected?.id.personID, let app else { return .failed }
        return await inTurn { [self] in
            do {
                let outcome = Self.marksInApp(photo) ? try await note(try await app.workspace.library(), person) : try await Task.detached(priority: .userInitiated) { try write(url) }.value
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
        deskReturn = nil
        var undone: [OriginalPhoto] = [], left: [OriginalPhoto] = []
        for step in steps.reversed() {
            let done = switch step.change {
            case .rating(let from, let to): await writeRating(step.photo, from ?? 0, ifStill: XMPMarks(rating: to))
            case .flag(let from, let to): await writeFlag(step.photo, from, ifStill: XMPMarks(flag: to))
            }
            switch done { case .written: undone.append(step.photo); case .changedElsewhere: left.append(step.photo); case .failed: break }
        }
        if let photo = steps.first?.photo, let index = desk?.groups.firstIndex(where: { $0.photos.contains { $0.id == photo.id } }) { desk?.index = index; deskReturn = photo.id }
        if undone.count == steps.count { deskMessage = L("已撤销：") + Self.photos(undone) }
        else if !left.isEmpty { deskMessage = (undone.isEmpty ? "" : L("已撤销：") + Self.photos(undone) + " · ") + Self.leftAsChanged(left, L("未撤销")) }
    }
    /// "DSC_1", or "3 张".
    private static func photos(_ list: [OriginalPhoto]) -> String { list.count == 1 ? list[0].stem : L("\(list.count) 张") }
    /// "DSC_1 已在其他软件中修改，未撤销"
    private static func leftAsChanged(_ list: [OriginalPhoto], _ what: String) -> String { L("\(photos(list)) 已在其他软件中修改，\(what)") }
    func deskSkip() { deskMessage = nil; deskError = nil; deskReturn = nil; desk?.index += 1 }
    func deskMove(_ offset: Int) {
        guard let current = desk else { return }
        deskMessage = nil; deskError = nil; deskReturn = nil
        desk?.index = min(max(0, current.index + offset), current.groups.count - 1)
    }

    /// Where the bird was found in this photo, if the model has looked at it.
    func region(of photo: OriginalPhoto?, in group: OriginalGroup) -> CGRect? {
        guard let photo else { return nil }
        if photo.id == group.cover.id, let region = group.coverRegion { return region }
        return review?.identifications[photo.id]?.region
    }
    /// What the desk zooms to and draws its box around: the bird itself when it can be found near where the model read it
    /// (with as much again around it), which is also what cards are cut around; else that place. Found once per photo and
    /// place, and kept with the readings.
    func deskPlace(_ photo: OriginalPhoto, area: CGRect?, image: CGImage) async -> DeskPlace? {
        guard let area else { return nil }
        // The box's corners are to be seen, so a little of the photo beyond them.
        guard let frame = await birdFrame(photo, area: area, image: image) else { return DeskPlace(view: area.insetBy(dx: -area.width * 0.06, dy: -area.height * 0.06), box: area) }
        let photo = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return DeskPlace(view: frame.insetBy(dx: -frame.width / 2, dy: -frame.height / 2), box: BirdPhotoReading.box(around: frame).intersection(photo))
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
                _ = await deskPlace(item.photo, area: region(of: item.photo, in: item.group), image: loaded.full)
            }
        }
    }
    func decisions(of photo: OriginalPhoto?) -> [OriginalDecision] {
        guard let photo else { return [] }
        guard let id = photo.workID else { return OriginalIdentity(photo).flatMap { decisions[$0] } ?? [] }
        return loneWorks.first { $0.photoID == id }.map(OriginalDecision.of) ?? []
    }

    /// Looks again at the place on screen, or lets the search decide by itself. Suggestions only; nothing is confirmed here.
    /// `drawn`: the place is a box drawn around the bird, which cards and covers are cut around from then on.
    /// With an adjustment, the identifier reads the brightened picture the person is looking at.
    @discardableResult
    func identify(_ photo: OriginalPhoto, within place: CGRect?, drawn: Bool = false, in group: OriginalGroup, adjustment: DeskAdjustment = DeskAdjustment()) async -> Bool {
        guard let file = url(photo), let cache = cache(for: photo), let identifier, let outing = selected, !looking, !deciding else { return false }
        looking = true; deskError = nil; deskMessage = nil
        defer { looking = false }
        do {
            let reading: BirdPhotoReading
            if let place, !adjustment.isNeutral {
                guard let source = await DeskPhotos.shared.photo(file)?.full,
                      let image = await Task.detached(priority: .userInitiated, operation: { adjustment.render(source) }).value else { throw BirdModelError.unreadableImage }
                reading = drawn ? try await identifier.read(image, drawn: place) : try await identifier.read(image, within: place)
            } else if let place { reading = drawn ? try await identifier.read(file, drawn: place) : try await identifier.read(file, within: place) } else { reading = try await identifier.read(file) }
            await cache.record(reading, for: photo, model: modelVersion)
            try? await cache.save()
            await loadDetail()
            guard selectedID == outing.id, var current = desk, let index = current.groups.firstIndex(where: { $0.id == group.id && $0.photos == group.photos }),
                  let result = review?.identifications[photo.id] else { return false }
            current.groups[index] = OriginalGroup(photos: group.photos, cover: photo, coverRegion: result.region, candidates: result.candidates, decision: group.decision, leftOut: group.leftOut)
            desk = current; pointedPhotos = place == nil ? pointedPhotos.subtracting([photo.id]) : pointedPhotos.union([photo.id])
            return true
        } catch { deskError = L("无法识别此照片：") + error.localizedDescription; return false }
    }

    /// `adding` keeps what is already decided and stays on the burst, so a second species can follow. `saved`: it is in the
    /// library; reading the outing again takes a while longer.
    func decide(_ photos: [OriginalPhoto], choice: OriginalChoice, title: String, group: OriginalGroup? = nil, adding: Bool = false, saved: (() -> Void)? = nil) async {
        guard let outing = selected, let app, !deciding, !looking, !photos.isEmpty else { return }
        deciding = true; deskError = nil; deskMessage = nil
        defer { justDecided = []; deciding = false }
        let chosen = Set(photos.map(\.id))
        var suggestions: [String: OriginalSuggestion] = [:]
        let works = photos.compactMap(\.workID), photos = photos.filter { $0.workID == nil }
        for photo in photos {
            if let best = review?.identifications[photo.id]?.candidates.first { suggestions[photo.id] = OriginalSuggestion(code: best.label.ebirdCode, score: best.score) }
        }
        do {
            let (receipt, named) = try await app.withEBirdReference(fetching: { self.deskMessage = L("正在取得 eBird 分类表…") }) {
                try await Self.write(photos, works, choice: choice, adding: adding, suggestions: suggestions, model: self.modelVersion, person: outing.id.personID, in: app)
            }
            deskMessage = nil
            let count = (receipt?.count ?? 0) + (named?.done.count ?? 0)
            guard count > 0 else { deskMessage = L("所选照片已标注\(title)"); return }
            decidedKept?.originals.formUnion(photos.compactMap { OriginalIdentity($0) })
            worksChanged = true; decisionsMade += 1; justDecided = chosen
            let isNew = (receipt?.taxonID ?? named?.taxonID).map { app.personalLifeDex.expect($0, person: outing.id.personID) } ?? false
            // Another outing was opened meanwhile: what is undone and said there is its own.
            if selectedID == outing.id {
                undoStack.append(UndoStep(batchID: (receipt?.count ?? 0) > 0 ? receipt?.batchID : nil, works: named.flatMap { $0.done.count > 0 ? $0.done : nil }, title: title, count: count, outing: outing.id, desk: desk))
                deskMessage = (adding ? L("已添加 \(title)：\(count) 张") : L("已确认 \(count) 张：\(title)")) + ((receipt?.worksUpdated ?? 0) > 0 ? L("，\(receipt?.worksUpdated ?? 0) 张成片已同步") : "")
            }
            if !adding, let desk, let group, desk.group?.id == group.id { advance(past: group, decided: chosen) }
            saved?()
            // It has its number at once, before the outing is read again, so that the atlas finds it there when it is opened next.
            if isNew, let library = try? await app.workspace.library() { await app.admitNewSpecies(library) }
            await readNamed(outing)
            await loadDetail()
        } catch { deskMessage = nil; deskError = (error as? OriginalDecisionError)?.errorDescription ?? app.describe(error) }
    }

    /// Originals and finished photos confirmed together: both are written, or neither.
    private static func write(_ photos: [OriginalPhoto], _ works: [UUID], choice: OriginalChoice, adding: Bool, suggestions: [String: OriginalSuggestion], model: String, person: UUID,
                              in app: AppModel) async throws -> (OriginalDecisionReceipt?, (done: PhotoIdentification, taxonID: UUID?)?) {
        let library = try await app.workspace.library()
        let receipt = photos.isEmpty ? nil : try await library.decideOriginals(photos, personID: person, choice: choice, adding: adding, suggestions: suggestions, model: model)
        guard !works.isEmpty else { return (receipt, nil) }
        do { return (receipt, try await library.decideWorks(works, choice: choice, adding: adding)) } catch {
            if let receipt, receipt.count > 0 { _ = try? await library.undoOriginalDecision(batchID: receipt.batchID) }
            throw error
        }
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
        guard let app, !deciding, let step = undoStack.popLast() else { return }
        deciding = true; deskError = nil; defer { deciding = false }
        do {
            let library = try await app.workspace.library(), count = step.count
            if let works = step.works { try await library.undoIdentification(works) }
            if let batch = step.batchID { try await library.undoOriginalDecision(batchID: batch) }
            worksChanged = true; decisionsMade += 1; decidedKept = nil; app.personalLifeDex.expectNothing()
            deskMessage = L("已撤销 \(count) 张：\(step.title)")
            // Back to the same burst, with the photos that had been left out where they were.
            if step.outing == selectedID, let before = step.desk, desk?.title == before.title, desk?.reach == before.reach { desk = before }
            await readNamed(selected)
            await loadDetail()
        } catch { deskError = (error as? OriginalDecisionError)?.errorDescription ?? app.describe(error) }
    }

    /// An outing made from photos has the birds named in them: they change with every decision, and are read before the photos
    /// are matched with them, or a bird just named stood both as off the list and as one still to be confirmed.
    private func readNamed(_ outing: Outing?) async {
        guard let outing, outing.fromPhotos != nil, let library = try? await app?.workspace.library(), let now = try? await library.outings(personID: outing.id.personID) else { return }
        take(now, of: outing.id.personID)
    }

    /// Other pages show what was decided here, species new to the atlas among it, once this page is left.
    func leave() {
        guard worksChanged, let app else { return }
        worksChanged = false
        Task {
            // The atlas reads itself as it opens, and turns over what is new; the rest waits until the cards are back.
            if app.selection == .species { await app.personalLifeDex.cardsAreDone { app.selection == .species } }
            await app.refresh()
        }
    }

    func cancel() { task?.cancel(); task = nil; work = nil; measuringStars = false; identifying = false }

    /// Stop from the progress line: processing pauses (and stays paused); the reading of the originals stops, to go on from there
    /// when asked to.
    func stop() {
        if isProcessing { pauseProcessing(); return }
        cancel()
        guard let root = originalsRoot else { return }
        Task { await cache(root).stopReading(); await loadDetail() }
    }
    /// The first reading of the originals was stopped before it was through: nothing is known of them yet.
    @Published private(set) var readingStopped = false
    func pauseProcessing() {
        // What was read or rated since the outing was last gone through stays counted, or the number would fall back.
        if let work, let left = work.total.map({ max(0, $0 - work.done) }) {
            if identifying { unreadCount = min(unreadCount, left) } else if measuringStars { starsPending = min(starsPending, left) }
        }
        cancel(); processingPaused = true
    }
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
        photo.workID != nil ? workFiles[photo.id] : chosenIDs.contains(photo.id) ? Self.disk.appendingPathComponent(photo.path) : originalsRoot?.appendingPathComponent(photo.path)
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
    /// `region` in pixels of the preview, or `part` as fractions of it; the whole picture with neither.
    func image(_ url: URL, region: CGRect?, part: CGRect? = nil, side: Int) async -> NSImage? {
        let key = "\(url.path)|\(region.map { "\($0)" } ?? "")\(part.map { "part\($0)" } ?? "")|\(side)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        if running >= 3 { await withCheckedContinuation { waiting.append($0) } } else { running += 1 }
        defer { if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() } }
        guard !Task.isCancelled else { return nil }
        let plain = key as String
        let value = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            autoreleasepool {
                // A RAW that has to be turned was kept lying down by versions up to 1.2.5: it goes by another name now.
                let isRaw = OriginalScanner.rawExtensions.contains(url.pathExtension.lowercased())
                let name = isRaw && BirdIdentifier.turn(of: url) ?? 1 != 1 ? plain + "|upright" : plain
                if let kept = Self.stored(url, key: name) { return kept }
                guard let made = part.map({ BirdIdentifier.thumbnail(url, part: $0, side: side) }) ?? BirdIdentifier.thumbnail(url, region: region, side: side) else { return nil }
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
    /// Not a kind of checklist but what is left to do (`OutingsModel.unfinished`): one choice at a time in the same menu.
    case unfinished
    /// Nor this: outings eBird has no checklist of, or whose checklist lacks birds the photos show (`OutingsModel.gaps`).
    case gaps
    static let key = "outings.checklistKind"
    func admits(_ outing: Outing) -> Bool {
        switch self { case .all: true; case .complete: outing.isComplete; case .incomplete: !outing.isComplete && outing.fromPhotos == nil; case .unfinished, .gaps: true }
    }
    /// What the list says it is narrowed to; nothing for all of them.
    var title: String? {
        switch self { case .all: nil; case .complete: L("完整清单"); case .incomplete: L("不完整清单"); case .unfinished: L("鉴定未完成", as: "filter"); case .gaps: L("待补记到 eBird") }
    }
}
