import Combine
import LinnetCore
import SwiftUI

/// Four orders: the number (which is also the order of first sightings), the taxonomic sequence, works, and the IUCN
/// category.
enum LifeDexSort: String, CaseIterable, Codable {
    case number = "个人编号", classification = "科学分类", photos = "确认作品", iucn = "保护等级"
    var title: String {
        switch self { case .number: L("按编号"); case .classification: L("按分类"); case .photos: L("按成片数"); case .iucn: L("按保护等级") }
    }
    /// The newest species, most works and the most threatened first; the taxonomic sequence from its start.
    var naturalDirection: BrowseSortDirection { self == .classification ? .ascending : .descending }
}
/// Species with a photo (a finished one, or an original named in the desk), or those still without.
enum LifeDexPictures: String, CaseIterable, Codable {
    case taken, missing
    var title: String { self == .taken ? L("已拍摄") : L("没拍到") }
}
/// What the atlas page is narrowed to and how it is ordered. Filters are a place (country or province, eBird's region
/// codes), a year in which the species was seen, and an order or family (scientific names, shown in Chinese).
struct LifeDexBrowsingState: Codable, Equatable {
    var search = ""
    var region: String?
    var year: String?
    var order: String?
    var family: String?
    var pictures: LifeDexPictures?
    var sort = LifeDexSort.number
    var direction = BrowseSortDirection.descending
    var visibleCount = 60
    var scrollID: UUID?
    var selectedID: UUID?
    var path: [UUID] = []
    /// As it is found when the app is opened again: the order and the filters stay, the search and the species left open do
    /// not. A day later nobody remembers a search, and the page looked as if everything were gone.
    var kept: Self {
        var value = self
        if !search.isEmpty { value.visibleCount = 60; value.scrollID = nil }
        value.search = ""; value.path = []; return value
    }
    /// What decides which species there are, and in what order; not the one chosen or open.
    var shape: Self { var value = self; value.selectedID = nil; value.path = []; value.scrollID = nil; return value }
    var hasFilters: Bool { region != nil || year != nil || order != nil || family != nil || pictures != nil }
    var hasQuery: Bool { hasFilters || !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    init() {}
    private enum CodingKeys: String, CodingKey { case newestFirst, search, region, year, order, family, pictures, sort, direction, visibleCount, scrollID, selectedID, path }
    /// Older saved states had other filters; they are dropped rather than left hiding species with no control to clear them.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        search = try c.decodeIfPresent(String.self, forKey: .search) ?? ""
        region = try c.decodeIfPresent(String.self, forKey: .region)
        year = try c.decodeIfPresent(String.self, forKey: .year)
        order = try c.decodeIfPresent(String.self, forKey: .order)
        family = try c.decodeIfPresent(String.self, forKey: .family)
        let oldSort = try c.decodeIfPresent(String.self, forKey: .sort) ?? "个人编号"
        // Orders that were dropped (scientific or local name, first sighting) fall back to the number.
        sort = LifeDexSort(rawValue: oldSort) ?? .number
        pictures = try c.decodeIfPresent(LifeDexPictures.self, forKey: .pictures)
        direction = try c.decodeIfPresent(BrowseSortDirection.self, forKey: .direction) ?? (["个人编号（降序）", "确认作品"].contains(oldSort) ? .descending : .ascending)
        // Until 2026-12-26 the atlas began with number 1, and that was kept whether anybody had chosen it or not.
        if sort == .number, try c.decodeIfPresent(Bool.self, forKey: .newestFirst) != true { direction = .descending }
        visibleCount = max(60, try c.decodeIfPresent(Int.self, forKey: .visibleCount) ?? 60)
        scrollID = try c.decodeIfPresent(UUID.self, forKey: .scrollID)
        selectedID = try c.decodeIfPresent(UUID.self, forKey: .selectedID)
        path = try c.decodeIfPresent([UUID].self, forKey: .path) ?? []
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(search, forKey: .search)
        try c.encodeIfPresent(region, forKey: .region); try c.encodeIfPresent(year, forKey: .year)
        try c.encodeIfPresent(order, forKey: .order); try c.encodeIfPresent(family, forKey: .family)
        try c.encodeIfPresent(pictures, forKey: .pictures); try c.encode(true, forKey: .newestFirst)
        try c.encode(sort, forKey: .sort); try c.encode(direction, forKey: .direction); try c.encode(visibleCount, forKey: .visibleCount)
        try c.encodeIfPresent(scrollID, forKey: .scrollID); try c.encodeIfPresent(selectedID, forKey: .selectedID); try c.encode(path, forKey: .path)
    }
}

/// Where and when a member saw a species, from their outings: years, and countries and provinces as eBird codes.
struct LifeDexSightings: Equatable {
    var years: Set<String> = []
    /// "yyyy-MM", for the statistics page's months.
    var months: Set<String> = []
    var regions: Set<String> = []
}
/// A member's outings in one year: how many, and how many complete eBird checklists they hold, each counted.
struct LifeDexOutingYear: Equatable { var outings = 0; var complete = 0 }

/// One choice in a filter menu, with how many species it holds; provinces and families sit indented under their parent.
struct LifeDexFilterOption: Identifiable, Equatable {
    let id: String
    let title: String
    let count: Int
    var indented = false
}

enum LifeDexMemberOrder {
    static func precedes(_ a: PersonalLifeDexEntry, _ b: PersonalLifeDexEntry) -> Bool {
        (a.owner.displayName.lowercased(), a.owner.id.uuidString) < (b.owner.displayName.lowercased(), b.owner.id.uuidString)
    }
}

/// The original shown for a species that has no finished photo yet: one confirmed in the identification desk.
struct OriginalCover: Equatable {
    let originalID: UUID
    let url: URL
    /// The bird itself, as fractions of the picture, looked for near where the identification desk read it.
    var subject: CGRect?
    /// The picture's size in pixels (the preview inside the RAW).
    var size: CGSize?
    /// How a person cut it.
    var crop: CoverCrop? = nil
    /// Chosen by a person, so shown although the species has finished photos.
    var isChosen = false
    /// When and where it was taken is known from this: the species' page opens on that day.
    var original: ConfirmedOriginal? = nil

    /// How sure the model has to be of a bird in a place for that place to stand for the bird's own outline.
    static let sure = 0.8
    /// Where an original's file is: in the member's originals folder, or (its path running from the top of the disk) in a
    /// folder chosen for one outing. Nil when it is in neither now.
    static func file(_ path: String, root: URL?) -> (url: URL, isChosen: Bool)? {
        if let own = root?.appendingPathComponent(path), FileManager.default.fileExists(atPath: own.path) { return (own, false) }
        let chosen = URL(fileURLWithPath: "/", isDirectory: true).appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: chosen.path) ? (chosen, true) : nil
    }

    /// The part of the picture decoded for showing it: a square about four birds wide (never under 800 pixels), so the
    /// bird can fill half a card from full-size pixels instead of an enlarged small copy. Nil decodes the whole picture.
    var around: CGRect? {
        guard let subject, let size, size.width > 0, size.height > 0 else { return nil }
        let bird = CGRect(x: subject.minX * size.width, y: subject.minY * size.height, width: subject.width * size.width, height: subject.height * size.height)
        let side = min(max(max(bird.width, bird.height) * 4, 800), size.width, size.height)
        return CGRect(x: min(max(bird.midX - side / 2, 0), size.width - side), y: min(max(bird.midY - side / 2, 0), size.height - side), width: side, height: side).integral
    }
    /// The part a box of this shape shows by itself, as fractions of the picture: cut from `around`, as on screen.
    func ownCut(aspect: CGFloat) -> CGRect? {
        guard let inside = subjectInside, let around, let size else { return nil }
        let cut = PhotoSubjectCache.crop(inside, size: around.size, aspect: aspect, focus: .original)
        return CoverCrop(cut.offsetBy(dx: around.minX, dy: around.minY), in: size).rect
    }
    /// Where the bird is within `around`, as fractions of it.
    var subjectInside: CGRect? {
        guard let subject, let size, let around else { return subject }
        return CGRect(x: (subject.minX * size.width - around.minX) / around.width, y: (subject.minY * size.height - around.minY) / around.height,
                      width: subject.width * size.width / around.width, height: subject.height * size.height / around.height)
    }
}

struct LifeDexCardRecord: Identifiable {
    var id: UUID { taxon.id }
    let taxon: Taxon
    let entries: [PersonalLifeDexEntry]
    var representativePhoto: Photo? { entries.sorted(by: LifeDexMemberOrder.precedes).compactMap(\.representativePhoto).first }
    var observed: Bool { entries.contains { $0.state.observed } }
    var photographed: Bool { entries.contains { $0.state.photographed } }
    var firstDate: String? { entries.compactMap { $0.state.discovery?.firstKnownOn }.min() }
    /// Among the species counted everywhere; one that waits for an answer (待核对), with nothing that dates it, is not.
    var counts: Bool { entries.contains(where: \.counts) }
    var group: ObservationGroup? {
        let l = taxon.fields.lineage
        return ObservationGroup.resolve(className: l.className, phylum: l.phylum, kingdom: l.kingdom, source: .manual, iconicName: nil)
    }
    private var photoIDs: Set<UUID> { Set(entries.flatMap { $0.state.evidence.filter { $0.kind == .photo }.map(\.recordID) }) }
    var photoCount: Int { photoIDs.count }
    /// The works of these species, each once: a photo of two species is on both cards and still one photo.
    static func workCount(_ records: [Self]) -> Int { records.reduce(into: Set<UUID>()) { $0.formUnion($1.photoIDs) }.count }
    /// Nil while it does not count; `place` is what it keeps meanwhile, for the order alone.
    func number(personID: UUID) -> Int? { entries.first { $0.owner.id == personID && $0.counts }?.number }
    func place(personID: UUID) -> Int? { entries.first { $0.owner.id == personID }?.number }
}

@MainActor final class LifeDexBrowserModel: ObservableObject {
    /// The member whose atlas is shown; there is no joint view. Nil only while a library has no members.
    @Published var personID: UUID? { didSet { if personID != oldValue { derivedRevision &+= 1; isTurning = false; waiting = []; expected = []; roundNumber = nil; lookForNews() } } }
    @Published private var browsing: [UUID: LifeDexBrowsingState] = [:]
    /// Every member's cards; `cards` keeps the selected member's entries.
    @Published private(set) var records: [LifeDexCardRecord] = [] { didSet { derivedRevision &+= 1 } }
    @Published private(set) var initialized: [UUID: Bool] = [:]
    @Published private(set) var people: [Person] = [] { didSet { derivedRevision &+= 1 } }
    /// What the app cannot settle by itself, by member.
    @Published private(set) var questions: [UUID: [LifeDexQuestion]] = [:]
    var openQuestions: [LifeDexQuestion] { personID.flatMap { questions[$0] } ?? [] }
    func question(_ taxonID: UUID) -> LifeDexQuestion? { personID.flatMap { questions[$0] }?.first { $0.taxon.id == taxonID } }
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    var aliases: [UUID: [String]] = [:] { didSet { derivedRevision &+= 1 } }
    /// eBird's code and checklist names per species, and eBird's own names in the preferred language by code.
    private var eBirdNames: [UUID: EBirdTaxonNames] = [:] { didSet { derivedRevision &+= 1 } }
    @Published private(set) var commonNames: [String: String] = [:] { didSet { derivedRevision &+= 1 } }
    /// eBird's taxonomic sequence and families by species code, in the language shown.
    @Published private(set) var taxonomy: [String: EBirdTaxonomyEntry] = [:] { didSet { derivedRevision &+= 1 } }
    private var sequenceByName: [String: Double] = [:] { didSet { derivedRevision &+= 1 } }
    /// eBird's species code by scientific name, so a name read from a file can be shown in the chosen language.
    private var codeByScientific: [String: String] = [:]
    /// Per member, per species: the years and places of their outings that list it.
    @Published private(set) var sightings: [UUID: [UUID: LifeDexSightings]] = [:] { didSet { derivedRevision &+= 1 } }
    /// Per member and species: every outing that lists it, earliest first; and per member and day, where they were. Set with `sightings`.
    private(set) var visits: [UUID: [UUID: [SpeciesVisit]]] = [:]
    private(set) var outingDays: [UUID: [String: [SpeciesVisit]]] = [:]
    func visits(_ taxonID: UUID) -> [SpeciesVisit] { personID.flatMap { visits[$0]?[taxonID] } ?? [] }
    /// How high the sun stood at the last sighting, for the sky of a card without a photo.
    func sun(_ record: LifeDexCardRecord) -> Double { visits(record.id).last?.sun ?? SkyLight.unknown }
    /// The pictures chosen for species on single outings, by outing and by `SpeciesVisit.slot`: the same ones the outing's own cards show.
    @Published private(set) var outingCovers: [OutingKey: [String: CoverChoice]] = [:] { didSet { derivedRevision &+= 1 } }
    /// Per member, per species without a finished photo: the confirmed original shown instead (see `refreshOriginalCovers`).
    @Published private(set) var originalCovers: [UUID: [UUID: OriginalCover]] = [:] { didSet { derivedRevision &+= 1 } }
    /// A member's originals folder on this Mac, as 设置 keeps it for this library (the outings page reads the same key).
    func originalsRoot(_ person: UUID) -> URL? {
        UserDefaults.standard.string(forKey: OutingsModel.originalsKey(library: libraryID, person: person)).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
    /// Bumped whenever anything the cards and their order are made from changes. `cards` and `filtered` were rebuilt,
    /// filtered and sorted on every read, and a page reads them many times per draw.
    private(set) var derivedRevision = 0
    private var cardsCache: (revision: Int, value: [LifeDexCardRecord])?
    private var countedCache: (revision: Int, value: [LifeDexCardRecord])?
    private var filteredCache: (revision: Int, iucn: Int, state: LifeDexBrowsingState, value: [LifeDexCardRecord])?
    /// Per member, per year ("yyyy").
    @Published private(set) var outingYears: [UUID: [String: LifeDexOutingYear]] = [:]
    func sightings(of card: LifeDexCardRecord) -> LifeDexSightings? { personID.flatMap { sightings[$0]?[card.id] } }
    private var namesLanguage: NameLanguage?
    private let nameStore = EBirdCommonNames()
    private var request = UUID()
    private var root: URL?
    private var libraryID: UUID?
    var state: LifeDexBrowsingState { personID.flatMap { browsing[$0] } ?? LifeDexBrowsingState() }
    /// The search each time it is another, wherever it was changed, for the field in the toolbar.
    var searches: some Publisher<String, Never> { $browsing.combineLatest($personID) { browsing, person in person.flatMap { browsing[$0]?.search } ?? "" }.removeDuplicates() }
    var selected: LifeDexCardRecord? { cards.first { $0.id == state.selectedID } }
    var currentPeople: [Person] { people.filter { $0.id == personID } }
    var scopeTitle: String { currentPeople.first?.displayName ?? "" }
    var numberingPerson: Person? { currentPeople.first }
    var isInitialized: Bool { let eligible = currentPeople.filter(\.canPrepareLifeDex); return !eligible.isEmpty && eligible.allSatisfy { initialized[$0.id] == true } }
    var cards: [LifeDexCardRecord] {
        if let cache = cardsCache, cache.revision == derivedRevision { return cache.value }
        guard let id = personID else { return [] }
        let value: [LifeDexCardRecord] = records.compactMap { record in
            let entries = record.entries.filter { $0.owner.id == id }
            return entries.isEmpty ? nil : LifeDexCardRecord(taxon: record.taxon, entries: entries)
        }
        cardsCache = (derivedRevision, value)
        return value
    }
    /// The species counted: every number of species in the app is one of these. Those that wait for an answer have a card, and count again once settled.
    var counted: [LifeDexCardRecord] {
        if let cache = countedCache, cache.revision == derivedRevision { return cache.value }
        let value = cards.filter(\.counts)
        countedCache = (derivedRevision, value)
        return value
    }
    /// Every name a species is known by here: the library's own (often only scientific and English), aliases, and eBird's
    /// Chinese or Japanese names, which the library's taxa usually lack.
    private func searchableNames(_ record: LifeDexCardRecord) -> [String] {
        let f = record.taxon.fields
        let names = [f.scientificName, f.chineseName ?? "", f.japaneseName ?? "", f.englishName ?? ""] + (aliases[record.id] ?? []) + (eBirdNames[record.id]?.checklistNames ?? [])
            + [eBirdNames[record.id]?.code.flatMap { commonNames[$0] } ?? ""]
        return names
    }
    /// As written in any of them (a search of two words may span two names), or a Chinese name typed in pinyin.
    private func names(_ record: LifeDexCardRecord, match term: String) -> Bool {
        let names = searchableNames(record)
        return names.joined(separator: " ").localizedCaseInsensitiveContains(term) || names.contains { PinyinName.found(term, in: $0) }
    }
    /// Species whose name, in any of those, contains the term: the works wall searches birds this way, as the atlas does.
    func taxonIDs(matchingName term: String) -> Set<UUID> {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        return Set(records.filter { names($0, match: term) }.map(\.taxon.id))
    }
    var filtered: [LifeDexCardRecord] {
        // Which species is open has no part in it.
        let state = state.shape, iucn = IUCNSync.shared.revision
        if let cache = filteredCache, cache.revision == derivedRevision, cache.iucn == iucn, cache.state == state { return cache.value }
        let value = computeFiltered(state)
        filteredCache = (derivedRevision, iucn, state, value)
        return value
    }
    private func computeFiltered(_ state: LifeDexBrowsingState) -> [LifeDexCardRecord] {
        cards.filter { card in
            guard state.search.isEmpty || names(card, match: state.search) else { return false }
            return matches(card, state)
        }.sorted { a, b in
            func compare<T: Comparable>(_ left: T, _ right: T) -> Bool { state.direction == .ascending ? left < right : left > right }
            func text(_ value: String) -> String { value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
            switch state.sort {
            case .number:
                if let person = numberingPerson {
                    let left = a.place(personID: person.id), right = b.place(personID: person.id)
                    if let left, let right, left != right { return compare(left, right) }
                    if (left != nil) != (right != nil) { return left != nil }
                }
            case .classification:
                // eBird's sequence keeps related species together; species eBird does not list follow by lineage.
                let left = sequence(a), right = sequence(b)
                if let left, let right, left != right { return compare(left, right) }
                if (left != nil) != (right != nil) { return left != nil }
                let x = text(TaxonomyLevel.allCases.compactMap { $0.value(in: a.taxon.fields.lineage) }.joined(separator: " / "))
                let y = text(TaxonomyLevel.allCases.compactMap { $0.value(in: b.taxon.fields.lineage) }.joined(separator: " / "))
                if x.isEmpty != y.isEmpty { return !x.isEmpty }
                if x != y { return compare(x, y) }
            case .photos: if a.photoCount != b.photoCount { return compare(a.photoCount, b.photoCount) }
            case .iucn:
                // Graded categories by how grave they are; DD, NE and species not yet asked about after them either way.
                let left = iucnSeverity(a), right = iucnSeverity(b)
                if let left, let right, left != right { return compare(left, right) }
                if (left != nil) != (right != nil) { return left != nil }
                if let person = numberingPerson, let x = a.place(personID: person.id), let y = b.place(personID: person.id), x != y { return x < y }
            }
            return (a.taxon.fields.scientificName, a.id.uuidString) < (b.taxon.fields.scientificName, b.id.uuidString)
        }
    }
    var visible: [LifeDexCardRecord] { Array(filtered.prefix(state.visibleCount)) }
    /// The species' kept IUCN category, if any; read from the background batch's results.
    func iucnCategory(_ record: LifeDexCardRecord) -> String? { IUCNSync.shared.categories[record.taxon.fields.scientificName] }
    private func iucnSeverity(_ record: LifeDexCardRecord) -> Int? { iucnCategory(record).flatMap(IUCNStatus.severity) }
    /// What each member chose for a species' cover.
    @Published private(set) var coverChoices: [UUID: [UUID: CoverChoice]] = [:] { didSet { derivedRevision &+= 1 } }
    enum Picture: Equatable { case work(UUID, CoverCrop?), original(OriginalCover) }
    /// What stands for a species on its card, its page and the home page: the original or the finished photo a person chose
    /// (cut as chosen), else its best finished photo, else a confirmed original.
    func picture(_ record: LifeDexCardRecord) -> Picture? {
        let original = originalCover(record)
        if let original, original.isChosen || record.representativePhoto == nil { return .original(original) }
        // The mark on the photo is one for the whole library: another member's cover takes it, but not what this one chose.
        if let choice = coverChoice(record), case .work(let id) = choice.picture, holds(id, record) { return .work(id, choice.crop) }
        guard let photo = bestWork(record) else { return nil }
        // The card shows one of the days as that day shows itself: what was chosen for it there counts here too.
        if let taken = SpeciesDay.taken(photo), let chosen = SpeciesVisit.underWay(taken, of: visits(record.id)).flatMap(outingCover), case .work(let id) = chosen.picture, holds(id, record) { return .work(id, chosen.crop) }
        return .work(photo.id, nil)
    }
    /// The finished photo on a species' card, for its page to open with before anything is read. Nil for an original, and for no picture.
    func cardWork(_ record: LifeDexCardRecord) -> Photo? {
        guard case .work(let id, _)? = picture(record) else { return nil }
        if let best = bestWork(record), best.id == id { return best }
        return chosenWorks[id]
    }
    /// The photos that were chosen for cards in place of their species' best.
    private var chosenWorks: [UUID: Photo] = [:]
    func readChosenWorks(store: LibraryStore) async {
        let wanted = Set(records.compactMap { record -> UUID? in if case .work(let id, _)? = picture(record), id != bestWork(record)?.id { id } else { nil } }).subtracting(chosenWorks.keys)
        guard !wanted.isEmpty, let found = try? await store.photos(ids: wanted) else { return }
        for photo in found { chosenWorks[photo.id] = photo }
    }
    /// The finished photo a species shows while nobody chose one: 精选, then the stars, then the auto-rating of the originals, then the latest day.
    @Published private(set) var bestWorks: [UUID: [UUID: Photo]] = [:] { didSet { derivedRevision &+= 1 } }
    func bestWork(_ record: LifeDexCardRecord) -> Photo? {
        for entry in record.entries.sorted(by: LifeDexMemberOrder.precedes) { if let photo = entry.representativePhoto { return bestWorks[entry.owner.id]?[record.id] ?? photo } }
        return nil
    }
    /// Of photos as good as each other by hand: every day's own, and of these the one the auto-rating found best, else the latest.
    nonisolated static func best(of equals: [Photo], score: (Photo) -> Double?) -> Photo? {
        Dictionary(grouping: equals) { SpeciesDay.taken($0).map { String($0.prefix(10)) } ?? "" }
            .compactMap { day, photos in SpeciesDay.best(photos, score: score).map { (score: score($0) ?? -1, day: day, photo: $0) } }
            .max { ($0.score, $0.day) < ($1.score, $1.day) }?.photo
    }
    private func readBestWorks(store: LibraryStore) async {
        let entries = records.flatMap { record in record.entries.filter { !$0.equalPhotos.isEmpty }.map { (person: $0.owner.id, taxon: record.id, photos: $0.equalPhotos) } }, library = libraryID
        // Without the ratings first, unless what stood there before is still among them.
        var best: [UUID: [UUID: Photo]] = [:]
        for entry in entries {
            let before = bestWorks[entry.person]?[entry.taxon]
            best[entry.person, default: [:]][entry.taxon] = entry.photos.first { $0.id == before?.id } ?? Self.best(of: entry.photos) { _ in nil }
        }
        if best != bestWorks { bestWorks = best }
        // One photo alone is the best whatever its rating.
        for (person, own) in Dictionary(grouping: entries.filter { $0.photos.count > 1 }, by: \.person) {
            let works = own.flatMap(\.photos), originals = await originals(behind: works, person: person, store: store)
            guard !originals.isEmpty else { continue }
            let scores = await scores(works: works, originals: originals, person: person)
            for entry in own { best[person]?[entry.taxon] = Self.best(of: entry.photos) { scores[$0.id] } }
        }
        guard library == libraryID, !Task.isCancelled else { return }
        if best != bestWorks { bestWorks = best }
    }
    /// The originals these finished photos may have been made of. They are looked up by the words of the photos' names, and all of a day are read only
    /// for a photo whose name does not have one as a word: every original of every species was read here, two seconds of each launch with years of them.
    private func originals(behind works: [Photo], person: UUID, store: LibraryStore) async -> [ConfirmedOriginal] {
        let shots = await Task.detached(priority: .userInitiated) {
            Set(works.flatMap { work in SpeciesDay.taken(work).map { taken in Self.words(of: work).map { [String($0), String(taken.prefix(10))] } } ?? [] })
        }.value
        let found = (try? await store.confirmedOriginals(personID: person, shots: shots)) ?? []
        let days = await Task.detached(priority: .userInitiated) {
            let named = Set(Self.madeOf(works: works, originals: found).map(\.work))
            return Set(works.filter { !named.contains($0.id) }.compactMap { SpeciesDay.taken($0).map { String($0.prefix(10)) } })
        }.value
        return found + ((try? await store.confirmedOriginals(personID: person, days: days)) ?? [])
    }
    private nonisolated static func words(of work: Photo) -> [Substring] { work.fields.originalFilename.split { !($0.isLetter || $0.isNumber || $0 == "_") } }
    /// The original each finished photo was made of: of the same day, its name within the photo's. Most often the name stands there as a word of its own,
    /// which is looked up; only for the others is every original of the day gone through.
    nonisolated static func madeOf(works: [Photo], originals: [ConfirmedOriginal]) -> [(work: UUID, path: String)] {
        var days: [String: [(stem: String, path: String)]] = [:], words: [String: [String: String]] = [:]
        for original in originals {
            let name = original.path[(original.path.lastIndex(of: "/").map { original.path.index(after: $0) } ?? original.path.startIndex)...], stem = String(name.lastIndex(of: ".").map { name[..<$0] } ?? name)
            guard !stem.isEmpty else { continue }
            let day = String(original.capturedAt.prefix(10))
            days[day, default: []].append((stem, original.path))
            if words[day]?[stem] == nil { words[day, default: [:]][stem] = original.path }
        }
        return works.compactMap { work in
            guard let day = SpeciesDay.taken(work).map({ String($0.prefix(10)) }), let there = days[day] else { return nil }
            let name = work.fields.originalFilename
            for word in Self.words(of: work) { if let path = words[day]?[String(word)] { return (work.id, path) } }
            return there.first { name.contains($0.stem) }.map { (work.id, $0.path) }
        }
    }
    /// How good the auto-rating found the original each finished photo was made of, told by the day and the name in the file's name.
    func scores(works: [Photo], originals: [ConfirmedOriginal], person: UUID) async -> [UUID: Double] {
        // Thousands of names against thousands: not where the window is drawn, which stood still for seconds.
        let pairs = await Task.detached(priority: .userInitiated) { Self.madeOf(works: works, originals: originals) }.value
        guard !pairs.isEmpty else { return [:] }
        // A photo of a folder chosen for one outing is known by its whole path.
        var found = await OriginalsCache.chosenFolders().coverHints(paths: pairs.map(\.path)).compactMapValues(\.score)
        if let root = originalsRoot(person) { found.merge(await OriginalsCache.shared(root: root).coverHints(paths: pairs.map(\.path)).compactMapValues(\.score)) { a, _ in a } }
        return pairs.reduce(into: [:]) { if let score = found[$1.path] { $0[$1.work] = score } }
    }
    /// What a person chose for a species on one outing.
    func outingCover(_ visit: SpeciesVisit) -> CoverChoice? { visit.outing.flatMap { key in visit.slot.flatMap { outingCovers[key]?[$0] } } }
    func setOutingCover(_ choice: CoverChoice?, outing: OutingKey, slot: String, store: LibraryStore) async throws {
        try await store.setOutingCoverChoice(choice, outing: [outing], slot: slot)
        tookOutingCover(choice, outing: outing, slot: slot)
        await readChosenWorks(store: store)
    }
    /// Also when it was chosen on 出行.
    func tookOutingCover(_ choice: CoverChoice?, outing: OutingKey, slot: String) { outingCovers[outing, default: [:]][slot] = choice }
    /// The original to show for each of these days of one species, chosen as for a species without a finished photo.
    func originalCovers(of days: [(id: String, originals: [ConfirmedOriginal])], taxon: UUID, person: UUID, store: LibraryStore, found: (String, OriginalCover) -> Void) async {
        let roots = originalsRoot(person).map { [person: $0] } ?? [:]
        for day in days {
            guard !Task.isCancelled else { return }
            if let cover = await covers(day.originals, store: store, roots: roots, picked: [:], bare: [[person, taxon]])[person]?[taxon] { found(day.id, cover) }
        }
    }
    /// Whether this finished photo is still counted as the species, its file there.
    func holds(_ photoID: UUID, _ record: LifeDexCardRecord, person: UUID? = nil) -> Bool {
        record.entries.contains { entry in (person == nil || entry.owner.id == person) && entry.state.evidence.contains { $0.kind == .photo && $0.recordID == photoID } }
    }
    /// What the species shows now, as the window of 封面和裁切 starts with it.
    func shownCover(_ record: LifeDexCardRecord, originals: [CoverEditor.Original]) -> CoverChoice? {
        switch picture(record) {
        case .work(let id, let crop): CoverChoice(picture: .work(id), crop: crop)
        case .original(let cover): originals.first { $0.url == cover.url }.map { CoverChoice(picture: .original($0.key), crop: cover.crop) }
        case nil: nil
        }
    }
    func coverChoice(_ record: LifeDexCardRecord) -> CoverChoice? {
        record.entries.sorted(by: LifeDexMemberOrder.precedes).lazy.compactMap { self.coverChoices[$0.owner.id]?[record.id] }.first
    }
    func hasPicture(_ record: LifeDexCardRecord) -> Bool { record.representativePhoto != nil || originalCover(record) != nil }
    /// The original standing in for a species' photo while it has no finished one, in the same member order.
    func originalCover(_ record: LifeDexCardRecord) -> OriginalCover? {
        for entry in record.entries.sorted(by: LifeDexMemberOrder.precedes) { if let cover = originalCovers[entry.owner.id]?[record.id], cover.isChosen || record.representativePhoto == nil { return cover } }
        return nil
    }
    /// How many of these species have a finished photo (the rest of `hasPicture` show an original).
    func worksCount(_ records: [LifeDexCardRecord]) -> Int { records.filter { $0.representativePhoto != nil }.count }
    var pictured: [LifeDexCardRecord] { filtered.filter { $0.counts && hasPicture($0) } }

    // MARK: Filters

    private func sighting(_ card: LifeDexCardRecord) -> LifeDexSightings? { sightings(of: card) }
    /// eBird's position by species code, else by scientific name for species whose code is not known.
    private func sequence(_ card: LifeDexCardRecord) -> Double? {
        eBirdNames[card.id]?.code.flatMap { taxonomy[$0]?.sequence } ?? sequenceByName[card.taxon.fields.scientificName.lowercased()]
    }
    private enum FilterKind { case region, year, taxon, pictures }
    private func matches(_ card: LifeDexCardRecord, _ state: LifeDexBrowsingState, ignoring: FilterKind? = nil) -> Bool {
        let l = card.taxon.fields.lineage
        if ignoring != .region, let region = state.region, sighting(card)?.regions.contains(region) != true { return false }
        if ignoring != .year, let year = state.year, sighting(card)?.years.contains(year) != true { return false }
        if ignoring != .taxon, let order = state.order, l.orderName != order { return false }
        if ignoring != .taxon, let family = state.family, l.family != family { return false }
        if ignoring != .pictures, let pictures = state.pictures, hasPicture(card) != (pictures == .taken) { return false }
        return true
    }
    /// Species a menu counts from: everything the other filters leave, so each count says what choosing it would show.
    private func pool(ignoring kind: FilterKind) -> [LifeDexCardRecord] {
        let state = state
        return counted.filter { matches($0, state, ignoring: kind) }
    }
    var regionOptions: [LifeDexFilterOption] {
        let pool = pool(ignoring: .region)
        var countries: [String: Int] = [:], provinces: [String: Int] = [:]
        for card in pool {
            for code in sighting(card)?.regions ?? [] { if code.contains("-") { provinces[code, default: 0] += 1 } else { countries[code, default: 0] += 1 } }
        }
        return countries.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.flatMap { country, count in
            [LifeDexFilterOption(id: country, title: OutingRegions.countryName(country), count: count)] +
                provinces.filter { $0.key.hasPrefix(country + "-") }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
                    .map { LifeDexFilterOption(id: $0.key, title: OutingRegions.provinceName($0.key), count: $0.value, indented: true) }
        }
    }
    var yearOptions: [LifeDexFilterOption] {
        var years: [String: Int] = [:]
        for card in pool(ignoring: .year) { for year in sighting(card)?.years ?? [] { years[year, default: 0] += 1 } }
        return years.sorted { $0.key > $1.key }.map { LifeDexFilterOption(id: $0.key, title: L("\($0.key) 年"), count: $0.value) }
    }
    /// Orders, each followed by its families; a family choice is stored as "family:" plus its name.
    var taxonOptions: [LifeDexFilterOption] {
        var orders: [String: [LifeDexCardRecord]] = [:]
        for card in pool(ignoring: .taxon) { if let order = card.taxon.fields.lineage.orderName, !order.isEmpty { orders[order, default: []].append(card) } }
        func first(_ cards: [LifeDexCardRecord]) -> Double { cards.compactMap(sequence).min() ?? .infinity }
        return orders.sorted { (first($0.value), $0.key) < (first($1.value), $1.key) }.flatMap { order, members in
            var families: [String: [LifeDexCardRecord]] = [:]
            for card in members { if let family = card.taxon.fields.lineage.family, !family.isEmpty { families[family, default: []].append(card) } }
            return [LifeDexFilterOption(id: order, title: orderName(order), count: members.count)] +
                families.sorted { (first($0.value), $0.key) < (first($1.value), $1.key) }
                    .map { LifeDexFilterOption(id: "family:" + $0.key, title: familyName($0.key), count: $0.value.count, indented: true) }
        }
    }
    var pictureOptions: [LifeDexFilterOption] {
        let pool = pool(ignoring: .pictures), taken = pool.filter(hasPicture).count
        return LifeDexPictures.allCases.map { LifeDexFilterOption(id: $0.rawValue, title: $0.title, count: $0 == .taken ? taken : pool.count - taken) }
    }
    var regionTitle: String? { state.region.map { $0.contains("-") ? OutingRegions.provinceName($0) : OutingRegions.countryName($0) } }
    var taxonTitle: String? { state.family.map(familyName) ?? state.order.map(orderName) }
    /// The order in Chinese when it is one of the bird orders, else its scientific name.
    func orderName(_ scientific: String) -> String { LifeDexOrderNames.chinese[scientific].map { L(text: $0) } ?? scientific }
    /// The family in Chinese from the fixed list; eBird's own family names are English only, so they are not used.
    func familyName(_ scientific: String) -> String { LifeDexFamilyNames.chinese[scientific].map { L(text: $0) } ?? scientific }
    func setTaxon(_ id: String?) {
        update(resetPage: true) { value in
            if let id, id.hasPrefix("family:") { value.family = String(id.dropFirst(7)); value.order = nil }
            else { value.order = id; value.family = nil }
        }
    }

    /// A name in this language when the library has none: the one on the person's own checklists (as outings show it) if that is the
    /// language they were exported in, else eBird's list. English always comes from the library.
    func localName(_ id: UUID, language: NameLanguage) -> String? {
        guard language != .english, let names = eBirdNames[id] else { return nil }
        return Self.localName(names, language: language, common: language == namesLanguage ? commonNames : [:])
    }
    /// `common` is eBird's own list in that language, by code.
    nonisolated static func localName(_ names: EBirdTaxonNames, language: NameLanguage, common: [String: String]) -> String? {
        names.checklistNames.first(where: language.writes) ?? names.code.flatMap { common[$0] }
    }
    /// eBird's name in the chosen language for a scientific name, as a file wrote it (English comes from the file or library).
    func localName(scientific: String, language: NameLanguage) -> String? {
        guard language != .english, language == namesLanguage, let code = codeByScientific[scientific.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] else { return nil }
        return commonNames[code]
    }
    /// The species' own page on eBird, or eBird itself when its code is not known; nil for a species that is not eBird's.
    func eBirdPage(_ taxon: Taxon) -> URL? {
        guard eBirdNames[taxon.id] != nil || taxon.fields.lineage.className == "Aves" else { return nil }
        return Self.eBirdPage(code: eBirdCode(taxon))
    }
    func eBirdCode(_ taxon: Taxon) -> String? { eBirdNames[taxon.id]?.code ?? codeByScientific[taxon.fields.scientificName.lowercased()] }
    func iucnSpecies(_ taxon: Taxon) -> IUCNSpecies { IUCNSpecies(taxon.fields.scientificName, code: eBirdCode(taxon)) }
    /// Its own page and nothing else: the name of a species does not lead to eBird's front page.
    func eBirdSpeciesPage(_ taxon: Taxon) -> URL? { Self.ownPage(eBirdPage(taxon)) }
    nonisolated static func ownPage(_ page: URL?) -> URL? { page.flatMap { $0.path.hasPrefix("/species/") ? $0 : nil } }
    nonisolated static func eBirdPage(code: String?) -> URL? {
        // The code goes into an address: letters and digits only, as eBird's are.
        guard let code, !code.isEmpty, code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return URL(string: "https://ebird.org") }
        return URL(string: "https://ebird.org/species/" + code)
    }
    func names(_ taxon: Taxon, preference: SpeciesNamePreference) -> SpeciesNamePresentation {
        // A species that just joined the library is not among the names read with it yet: found by its scientific name.
        let language = preference.language()
        var found = localName(taxon.id, language: language) ?? localName(scientific: taxon.fields.scientificName, language: language)
        // With no list of eBird's in this language yet, the checklist's own name in another is still the familiar one.
        if found == nil, language != .english { found = eBirdNames[taxon.id]?.checklistNames.first { !NameLanguage.english.writes($0) } }
        return SpeciesNamePresentation(taxon.fields, preference: preference, fallback: found)
    }
    /// eBird's names in the language shown; refreshed online like the outings page, unless the library is set to stay offline.
    func loadNames(_ language: NameLanguage, store: LibraryStore) async {
        // Read on every visit to 图鉴; set only when it changed, as each set re-sorts every card.
        if let fresh = try? await store.eBirdTaxonNames(), fresh != eBirdNames { eBirdNames = fresh }
        guard namesLanguage != language else { return }
        namesLanguage = language
        commonNames = language == .english ? [:] : await nameStore.cached(language)
        setTaxonomy(await nameStore.cachedTaxonomy(language))
        let offline = (try? await store.taxonomySyncSettings().offlineOnly) ?? true
        guard !offline, let fresh = try? await nameStore.names(language), namesLanguage == language else { return }
        if language != .english { commonNames = fresh }
        setTaxonomy(await nameStore.cachedTaxonomy(language))
    }
    private func setTaxonomy(_ value: [String: EBirdTaxonomyEntry]) {
        guard !value.isEmpty else { return }
        taxonomy = value
        sequenceByName = Dictionary(value.values.compactMap { entry in entry.scientific.map { ($0.lowercased(), entry.sequence) } }, uniquingKeysWith: min)
        codeByScientific = Dictionary(value.compactMap { code, entry in entry.scientific.map { ($0.lowercased(), code) } }, uniquingKeysWith: { first, _ in first })
    }

    func update(resetPage: Bool = false, _ transform: (inout LifeDexBrowsingState) -> Void) {
        var value = state; transform(&value)
        if resetPage { value.visibleCount = 60; value.scrollID = nil }
        guard let personID else { return }
        browsing[personID] = value
        if resetPage, let id = value.selectedID, !filtered.contains(where: { $0.id == id }) { value.selectedID = nil; browsing[personID] = value }
        persist()
    }
    func clearFilters() { update(resetPage: true) { value in value.region = nil; value.year = nil; value.order = nil; value.family = nil; value.pictures = nil } }
    /// The whole atlas from the top, no species open: nothing filtered or searched away, in the order last chosen.
    func showAll() {
        clearFilters()
        update(resetPage: true) { $0.search = ""; $0.selectedID = nil; $0.path = [] }
        ScrollMemory.saved["atlas"] = nil
    }
    func select(_ id: UUID?) { update { $0.selectedID = id } }
    func openSelected() { if let id = state.selectedID, filtered.contains(where: { $0.id == id }) { update { $0.path = [id] } } }
    func fail(_ error: Error) { self.error = error.localizedDescription; loading = false }
    func binding<Value>(_ key: WritableKeyPath<LifeDexBrowsingState, Value>, resetPage: Bool = false) -> Binding<Value> {
        Binding(get: { self.state[keyPath: key] }, set: { value in self.update(resetPage: resetPage) { $0[keyPath: key] = value } })
    }
    func clearForLibrary(_ root: URL, libraryID: UUID? = nil) {
        guard self.root != root || (libraryID != nil && self.libraryID != libraryID) else { return }
        self.root = root; self.libraryID = libraryID
        records = []; questions = [:]; initialized = [:]; people = []; aliases = [:]; eBirdNames = [:]; error = nil; request = UUID(); loadedFor = nil; coversRead = false; waiting = []; expected = []; roundNumber = nil
        if let data = UserDefaults.standard.data(forKey: preferencesKey(root)), let saved = try? JSONDecoder().decode([UUID: LifeDexBrowsingState].self, from: data) { browsing = saved.mapValues(\.kept) }
        else { browsing = [:] }
    }
    /// What the cards were last read for: the library, its members and the library's change stamp at the time.
    private var loadedFor: String?
    /// Read, and nothing there for this member.
    var isKnownEmpty: Bool { loadedFor != nil && !loading && cards.isEmpty }
    func load(store: LibraryStore, root: URL, people: [Person]) async {
        let identity = await store.snapshotIdentity()
        clearForLibrary(root, libraryID: identity)
        let available = people.filter(\.isAvailableForPerspective)
        // 首页, 统计 and 图鉴 each read the atlas when they open, and a refresh reads it again: nothing has changed since
        // the last read unless something was written, so that read stands (it took one to two seconds each time).
        let stamp = try? await store.changeStamp()
        let key = stamp.map { "\(identity)|\(root.path)|\(available.map(\.id.uuidString).joined(separator: ","))|\($0)" }
        if let key, key == loadedFor, error == nil, self.people.map(\.id) == available.map(\.id) { await refreshOriginalCovers(store: store); return }
        let token = UUID(); request = token; loading = true; error = nil
        defer { if request == token { loading = false } }
        self.people = available
        guard !self.people.isEmpty else { records = []; initialized = [:]; loadedFor = key; return }
        do {
            let overview = try await store.lifeDexOverview(personIDs: self.people.map(\.id), reviewPersonIDs: self.people.filter(\.canPrepareLifeDex).map(\.id))
            let status = Dictionary(uniqueKeysWithValues: self.people.map { ($0.id, overview.initializedPeople.contains($0.id)) })
            var names: [UUID: [String]] = [:], offset = 0
            while true {
                let batch = try await store.taxonNames(limit: 10_000, offset: offset)
                for name in batch { names[name.fields.taxonID, default: []].append(name.fields.name) }
                if batch.count < 10_000 { break }; offset += batch.count
            }
            let ebird = try await store.eBirdTaxonNames()
            let outings = (try? await store.outings()) ?? []
            guard token == request, self.root == root, !Task.isCancelled else { return }
            eBirdNames = ebird
            var seen: [UUID: [UUID: LifeDexSightings]] = [:], perYear: [UUID: [String: LifeDexOutingYear]] = [:]
            var met: [UUID: [UUID: [SpeciesVisit]]] = [:], places: [UUID: [String: [SpeciesVisit]]] = [:]
            for outing in outings {
                let regions = [OutingRegions.country(outing), OutingRegions.province(outing)].compactMap { $0 }
                places[outing.person.id, default: [:]][outing.date, default: []].append(SpeciesVisit(outing, species: nil))
                for species in outing.species { if let taxon = species.taxonID { met[outing.person.id, default: [:]][taxon, default: []].append(SpeciesVisit(outing, species: species)) } }
                let year = String(outing.date.prefix(4)), month = String(outing.date.prefix(7))
                perYear[outing.person.id, default: [:]][year, default: LifeDexOutingYear()].outings += outing.listCount
                // 份完整清单: the complete checklists themselves, not the outings that have one.
                perYear[outing.person.id, default: [:]][year, default: LifeDexOutingYear()].complete += outing.completeChecklistCount
                for taxon in Set(outing.species.compactMap(\.taxonID)) {
                    seen[outing.person.id, default: [:]][taxon, default: LifeDexSightings()].years.insert(year)
                    seen[outing.person.id, default: [:]][taxon, default: LifeDexSightings()].months.insert(month)
                    seen[outing.person.id, default: [:]][taxon, default: LifeDexSightings()].regions.formUnion(regions)
                }
            }
            visits = met.mapValues { $0.mapValues { $0.sorted(by: SpeciesVisit.before) } }; outingDays = places.mapValues { $0.mapValues { $0.sorted(by: SpeciesVisit.before) } }
            sightings = seen; outingYears = perYear
            questions = Dictionary(grouping: overview.questions, by: \.personID)
            records = overview.joint.map { LifeDexCardRecord(taxon: $0.taxon, entries: $0.personalEntries) }
            initialized = status; aliases = names
            // New species (at launch or after an import) get their IUCN status in one batch, in the background.
            let offline = (try? await store.taxonomySyncSettings().offlineOnly) ?? false
            IUCNSync.shared.update(records.map { iucnSpecies($0.taxon) }, offline: offline)
            loadedFor = key
        } catch { if token == request, !Task.isCancelled { self.error = error.localizedDescription; loadedFor = nil } }
        await refreshOriginalCovers(store: store) { if self.request == token { self.loading = false } }
    }

    /// For each member's species with no finished photo, picks the confirmed original to show: the most Lightroom stars
    /// (read from the .xmp beside it), then the best measured photo of the bird (kept by the outings page), then the one
    /// the model was surest of, then the latest taken, among those whose file is there now and whose bird can be found, in
    /// the member's originals folder or in a folder chosen for one outing. With no bird's outline found in any, the place the
    /// model read one in with little doubt will do. Only reads the folders; read again whenever the atlas is read, so stars
    /// set since and folders plugged in count.
    ///
    /// Once they have been read, only the species that have no picture yet are looked at first, and `ready` is called: with hundreds of
    /// species the whole takes three seconds, and a new bird's card would lie face down that long.
    func refreshOriginalCovers(store: LibraryStore, ready: () -> Void = {}) async {
        let choices = (try? await store.speciesCoverChoices(personIDs: Array(Set(records.flatMap { $0.entries.map(\.owner.id) })))) ?? [:]
        if choices != coverChoices { coverChoices = choices }
        if let single = try? await store.outingCovers(personIDs: Array(Set(records.flatMap { $0.entries.map(\.owner.id) }))), single != outingCovers { outingCovers = single }
        await readBestWorks(store: store)
        await readChosenWorks(store: store)
        // By member and species: the original chosen, or (without a finished photo) the one the app would choose.
        var wanted: [UUID: Set<UUID>] = [:], roots: [UUID: URL] = [:], picked: [[UUID]: (key: String, crop: CoverCrop?)] = [:], bare = Set<[UUID]>()
        for record in records {
            for entry in record.entries {
                if case .original(let key)? = choices[entry.owner.id]?[record.id]?.picture { picked[[entry.owner.id, record.id]] = (key, choices[entry.owner.id]?[record.id]?.crop) } else if record.representativePhoto != nil { continue }
                if record.representativePhoto == nil { bare.insert([entry.owner.id, record.id]) }
                wanted[entry.owner.id, default: []].insert(record.id)
            }
        }
        for person in wanted.keys { if let root = originalsRoot(person) { roots[person] = root } }
        guard !wanted.isEmpty, let confirmed = try? await store.confirmedOriginals(personIDs: Array(wanted.keys), taxonIDs: wanted.values.reduce(into: []) { $0.formUnion($1) }), !confirmed.isEmpty else {
            if !originalCovers.isEmpty { originalCovers = [:] }
            coversRead = true; lookForNews(); return
        }
        let candidates = confirmed.filter { wanted[$0.personID]?.contains($0.taxonID) ?? false }, library = libraryID
        if coversRead {
            let new = candidates.filter { bare.contains([$0.personID, $0.taxonID]) && originalCovers[$0.personID]?[$0.taxonID] == nil }
            if !new.isEmpty {
                let found = await covers(new, store: store, roots: roots, picked: picked, bare: bare)
                guard library == libraryID, !Task.isCancelled else { return }
                if !found.isEmpty { originalCovers.merge(found) { $0.merging($1) { _, new in new } } }
            }
            lookForNews(); ready()
        }
        let all = await covers(candidates, store: store, roots: roots, picked: picked, bare: bare)
        guard library == libraryID else { return }
        if all != originalCovers { originalCovers = all }
        coversRead = true; lookForNews()
    }
    /// The originals to show have been looked for in this library since it was opened.
    private var coversRead = false
    private func covers(_ candidates: [ConfirmedOriginal], store: LibraryStore, roots: [UUID: URL], picked: [[UUID]: (key: String, crop: CoverCrop?)], bare: Set<[UUID]>) async -> [UUID: [UUID: OriginalCover]] {
        // What the outings page found in these originals: the bird's place and how good each photo of it is.
        var hints: [UUID: [String: OriginalCoverHint]] = [:], caches: [UUID: OriginalsCache] = [:]
        for (person, root) in roots {
            let paths = candidates.filter { $0.personID == person }.map(\.path)
            let cache = OriginalsCache.shared(root: root); caches[person] = cache
            hints[person] = await cache.coverHints(paths: paths)
        }
        // A photo of a folder chosen for one outing is known by its path from the top of the disk.
        let chosen = OriginalsCache.chosenFolders(), chosenHints = await chosen.coverHints(paths: candidates.map(\.path))
        // A JPEG's stars are in the library, a RAW's beside it.
        var kept: [UUID: [OriginalNoteKey: XMPMarks]] = [:]
        for person in Set(candidates.map(\.personID)) { kept[person] = try? await store.originalMarks(personID: person) }
        let known = hints, inApp = kept, places = roots, chosenByHand = picked, without = bare
        let found = await Task.detached(priority: .utility) { () -> (covers: [UUID: [UUID: OriginalCover]], frames: [(person: UUID?, path: String, area: CGRect, frame: CGRect?)]) in
            let files = Dictionary(candidates.map { ($0.path + $0.personID.uuidString, OriginalCover.file($0.path, root: places[$0.personID])) }, uniquingKeysWith: { a, _ in a })
            func file(_ original: ConfirmedOriginal) -> (url: URL, isChosen: Bool)? { files[original.path + original.personID.uuidString] ?? nil }
            func url(_ original: ConfirmedOriginal) -> URL? { file(original)?.url }
            func hint(_ original: ConfirmedOriginal) -> OriginalCoverHint? { file(original)?.isChosen == true ? chosenHints[original.path] : known[original.personID]?[original.path] }
            let marks = XMPRating.marks(for: candidates.compactMap(url))
            var result: [UUID: [UUID: OriginalCover]] = [:], frames: [(person: UUID?, path: String, area: CGRect, frame: CGRect?)] = []
            for (key, group) in Dictionary(grouping: candidates, by: { [$0.personID, $0.taxonID] }) {
                if let choice = chosenByHand[key], let original = group.first(where: { OriginalNoteKey(path: $0.path, capturedAt: $0.capturedAt, fileSize: 0).text == choice.key }), let picture = url(original) {
                    let bird = (hint(original)?.frame ?? nil) ?? hint(original)?.subject
                    result[key[0], default: [:]][key[1]] = OriginalCover(originalID: original.originalID, url: picture, subject: bird, size: hint(original)?.size, crop: choice.crop?.standing(in: picture), isChosen: true, original: original); continue
                }
                // Its file is away: the finished photos stand for the species meanwhile.
                guard without.contains(key) else { continue }
                let ranked = ConfirmedOriginal.ranked(group, rating: { original in
                    guard let file = url(original), let mark = marks[file]?.meaning ?? inApp[original.personID]?[OriginalNoteKey(path: original.path, capturedAt: original.capturedAt, fileSize: 0)] else { return nil }
                    return mark.flag == .rejected ? -1 : mark.rating
                }, quality: { hint($0)?.score }, confidence: { hint($0)?.confidence }, exists: { url($0) != nil })
                // Framed on the bird itself, looked for near where the model read it. A photo not read yet (its outing
                // not processed on this Mac), or where the bird cannot be found, gives way to the next best; a few are
                // looked at, and with none, and no place the model was sure of, the species shows no original rather than a
                // picture without its bird (a bus, a ferris wheel: photos of a burst named together).
                var looks = 0
                for original in ranked {
                    guard let picture = url(original), let area = hint(original)?.area else { continue }
                    var frame = hint(original)?.frame
                    if frame == nil {
                        guard looks < 3 else { break }
                        looks += 1
                    }
                    if frame == nil, let looked = BirdIdentifier.birdFrame(at: picture, around: area) {
                        frames.append((file(original)?.isChosen == true ? nil : original.personID, original.path, area, looked.frame))
                        frame = .some(looked.frame.map { CGRect(x: $0.minX / looked.size.width, y: $0.minY / looked.size.height,
                                                                width: $0.width / looked.size.width, height: $0.height / looked.size.height) })
                    }
                    if let bird = frame ?? nil, let size = hint(original)?.size {
                        result[key[0], default: [:]][key[1]] = OriginalCover(originalID: original.originalID, url: picture, subject: bird, size: size, original: original); break
                    }
                }
                // None of them read on this Mac yet (processing is off, or what was read is gone): the person has confirmed the
                // species in them, so it counts as photographed and shows the first of them whole.
                if ranked.allSatisfy({ hint($0)?.area == nil }), let first = ranked.first(where: { url($0) != nil }), let picture = url(first) {
                    result[key[0], default: [:]][key[1]] = OriginalCover(originalID: first.originalID, url: picture, original: first)
                }
                if result[key[0]]?[key[1]] == nil, let sure = ranked.filter({ (hint($0)?.confidence ?? 0) >= OriginalCover.sure }).max(by: { (hint($0)?.confidence ?? 0) < (hint($1)?.confidence ?? 0) }),
                   let picture = url(sure), let place = hint(sure)?.subject, let size = hint(sure)?.size {
                    result[key[0], default: [:]][key[1]] = OriginalCover(originalID: sure.originalID, url: picture, subject: place, size: size, original: sure)
                }
            }
            return (result, frames)
        }.value
        if !found.frames.isEmpty {
            for item in found.frames { await (item.person.map { caches[$0] } ?? chosen)?.record(frame: item.frame, area: item.area, path: item.path) }
            for cache in Array(caches.values) + [chosen] { try? await cache.save() }
        }
        return found.covers
    }

    // MARK: Cards face down

    /// Species that have a photo now and whose card has not been turned over yet (`AtlasTurning`).
    @Published private(set) var waiting: Set<UUID> = []
    /// Named on originals just now, on a page that does not read the atlas: seen to when it is read next.
    @Published private(set) var expected: Set<UUID> = []
    /// A round number of the life list reached since the atlas was last open.
    @Published private(set) var roundNumber: Int?
    /// The cards are up: what they stand for is kept as seen already, but their cells stay empty until they are back.
    private var isTurning = false
    /// Something is to be seen in the atlas: the dot on it in the rail.
    var hasNews: Bool { !waiting.isEmpty || !expected.isEmpty || roundNumber != nil }
    private var turnedKey: String? { personID.flatMap { person in libraryID.map { "lifedex.turned.v1.\($0.uuidString).\(person.uuidString)" } } }
    private var turned: AtlasTurned? {
        get { turnedKey.flatMap { UserDefaults.standard.data(forKey: $0) }.flatMap { try? JSONDecoder().decode(AtlasTurned.self, from: $0) } }
        set { if let key = turnedKey, let newValue, let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) } }
    }
    /// A photo counts as had when its species was named on one, whether its file can be read now or not.
    private func hasHadPhoto(_ card: LifeDexCardRecord) -> Bool { card.photographed || hasPicture(card) }
    /// What there is to turn over, each time the atlas and the originals' files have been read. The first time a member's atlas is read at
    /// all, what it holds then has been seen: a library of years is not turned over card by card.
    func lookForNews() {
        guard !isTurning, loadedFor != nil, let person = personID, turnedKey != nil else { return }
        let cards = cards, count = counted.count, reached = LifeMilestones.reached(in: cards, personID: person), highest = reached.last?.count ?? 0
        if !expected.isEmpty { expected = [] }
        guard var seen = turned else {
            turned = AtlasTurned(species: Set(cards.filter(hasHadPhoto).map(\.id)), milestone: highest, known: count); return
        }
        // One that does not count yet is turned over when it does.
        let found = Set(cards.filter { $0.counts && hasPicture($0) && !seen.species.contains($0.id) }.map(\.id))
        if found != waiting { waiting = found }
        // Only one reached by going out: a first import, or years of checklists at once, passes many round numbers that are long past.
        if highest > seen.milestone {
            if seen.known > 0, count - seen.known <= AtlasTurned.mostAtOnce, LifeMilestones.recent(reached, today: LifeMilestones.day.string(from: Date()), days: 120) != nil {
                if roundNumber != highest { roundNumber = highest }
            } else { seen.milestone = highest; turned = seen }
        }
        if roundNumber == nil, seen.known != count { seen.known = count; turned = seen }
    }
    /// Named on an original this moment: the atlas will have its card to turn. Says whether it is new there.
    @discardableResult func expect(_ taxon: UUID, person: UUID) -> Bool {
        guard person == personID, !expected.contains(taxon), let turned, !turned.species.contains(taxon) else { return false }
        expected.insert(taxon); return true
    }
    func expectNothing() { if !expected.isEmpty { expected = [] } }
    /// Kept as seen from the moment the cards are taken up, so that leaving the page halfway does not bring them again.
    func keepTurned() {
        guard var seen = turned else { return }
        isTurning = true; areUp = true; seen.species.formUnion(waiting); seen.milestone = max(seen.milestone, roundNumber ?? 0); seen.known = counted.count; turned = seen
    }
    /// The cells show their photos.
    func showTurned() {
        isTurning = false
        if !waiting.isEmpty { waiting = [] }
        if roundNumber != nil { roundNumber = nil }
    }
    /// Put back, and the round number after them gone.
    func putAway() { areUp = false }
    private var areUp = false
    /// Until there is nothing to turn over any more. Reading everything else anew takes the library for seconds, and draws the window again.
    func cardsAreDone(while onPage: () -> Bool) async {
        let limit = ContinuousClock.now + .seconds(15)
        while hasNews || areUp, onPage(), ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(150)) }
    }
    private func preferencesKey(_ root: URL) -> String { "lifedex.browsing.v3." + (libraryID?.uuidString ?? "") + "." + root.standardizedFileURL.path }
    private func persist() { if let root, let data = try? JSONEncoder().encode(browsing.mapValues(\.kept)) { UserDefaults.standard.set(data, forKey: preferencesKey(root)) } }
}
