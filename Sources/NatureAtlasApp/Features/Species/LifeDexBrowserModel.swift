import NatureAtlasCore
import SwiftUI

/// Four orders: the number (which is also the order of first sightings), the taxonomic sequence, works, and the IUCN
/// category.
enum LifeDexSort: String, CaseIterable, Codable {
    case number = "个人编号", classification = "科学分类", photos = "确认作品", iucn = "保护等级"
    var title: String {
        switch self { case .number: "按编号"; case .classification: "按分类"; case .photos: "按成片数"; case .iucn: "按保护等级" }
    }
    /// Most works and the most threatened first; everything else from the start.
    var naturalDirection: BrowseSortDirection { self == .photos || self == .iucn ? .descending : .ascending }
}
/// What the atlas page is narrowed to and how it is ordered. Filters are a place (country or province, eBird's region
/// codes), a year in which the species was seen, and an order or family (scientific names, shown in Chinese).
struct LifeDexBrowsingState: Codable, Equatable {
    var search = ""
    var region: String?
    var year: String?
    var order: String?
    var family: String?
    var sort = LifeDexSort.number
    var direction = BrowseSortDirection.ascending
    var visibleCount = 60
    var scrollID: UUID?
    var selectedID: UUID?
    var path: [UUID] = []
    var hasFilters: Bool { region != nil || year != nil || order != nil || family != nil }
    var hasQuery: Bool { hasFilters || !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    init() {}
    private enum CodingKeys: String, CodingKey { case search, region, year, order, family, sort, direction, visibleCount, scrollID, selectedID, path }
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
        direction = try c.decodeIfPresent(BrowseSortDirection.self, forKey: .direction) ?? (["个人编号（降序）", "确认作品"].contains(oldSort) ? .descending : .ascending)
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

    /// The part of the picture decoded for showing it: a square about four birds wide (never under 800 pixels), so the
    /// bird can fill half a card from full-size pixels instead of an enlarged small copy. Nil decodes the whole picture.
    var around: CGRect? {
        guard let subject, let size, size.width > 0, size.height > 0 else { return nil }
        let bird = CGRect(x: subject.minX * size.width, y: subject.minY * size.height, width: subject.width * size.width, height: subject.height * size.height)
        let side = min(max(max(bird.width, bird.height) * 4, 800), size.width, size.height)
        return CGRect(x: min(max(bird.midX - side / 2, 0), size.width - side), y: min(max(bird.midY - side / 2, 0), size.height - side), width: side, height: side).integral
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
    var needsReview: Bool { entries.contains { !$0.state.reviewReasons.isEmpty } }
    var needsReconciliation: Bool { entries.contains( where: \.needsReconciliation) }
    var firstDate: String? { entries.compactMap { $0.state.discovery?.firstKnownOn }.min() }
    var group: ObservationGroup? {
        let l = taxon.fields.lineage
        return ObservationGroup.resolve(className: l.className, phylum: l.phylum, kingdom: l.kingdom, source: .manual, iconicName: nil)
    }
    private var photoIDs: Set<UUID> { Set(entries.flatMap { $0.state.evidence.filter { $0.kind == .photo }.map(\.recordID) }) }
    var photoCount: Int { photoIDs.count }
    /// The works of these species, each once: a photo of two species is on both cards and still one photo.
    static func workCount(_ records: [Self]) -> Int { records.reduce(into: Set<UUID>()) { $0.formUnion($1.photoIDs) }.count }
    func number(personID: UUID) -> Int? { entries.first { $0.owner.id == personID }?.permanentNumber }
}

@MainActor final class LifeDexBrowserModel: ObservableObject {
    /// The member whose atlas is shown; there is no joint view. Nil only while a library has no members.
    @Published var personID: UUID? { didSet { if personID != oldValue { derivedRevision &+= 1 } } }
    @Published private var browsing: [UUID: LifeDexBrowsingState] = [:]
    /// Every member's cards; `cards` keeps the selected member's entries.
    @Published private(set) var records: [LifeDexCardRecord] = [] { didSet { derivedRevision &+= 1 } }
    @Published private(set) var initialized: [UUID: Bool] = [:]
    @Published private(set) var people: [Person] = [] { didSet { derivedRevision &+= 1 } }
    @Published private(set) var reviewCount = 0
    /// Species already seen or photographed that still wait for a number.
    @Published private(set) var waitingCount = 0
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
    /// Per member, per species without a finished photo: the confirmed original shown instead (see `refreshOriginalCovers`).
    @Published private(set) var originalCovers: [UUID: [UUID: OriginalCover]] = [:] { didSet { derivedRevision &+= 1 } }
    /// A member's originals folder on this Mac, as 设置 keeps it for this library (the outings page reads the same key).
    func originalsRoot(_ person: UUID) -> URL? {
        UserDefaults.standard.string(forKey: OutingsModel.originalsKey(library: libraryID, person: person)).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
    /// Bumped whenever anything the cards and their order are made from changes. `cards` and `filtered` were rebuilt,
    /// filtered and sorted on every read, and a page reads them many times per draw.
    private var derivedRevision = 0
    private var cardsCache: (revision: Int, value: [LifeDexCardRecord])?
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
    /// Every name a species is known by here: the library's own (often only scientific and English), aliases, and eBird's
    /// Chinese or Japanese names, which the library's taxa usually lack.
    private func searchableNames(_ record: LifeDexCardRecord) -> String {
        let f = record.taxon.fields
        let names = [f.scientificName, f.chineseName ?? "", f.japaneseName ?? "", f.englishName ?? ""] + (aliases[record.id] ?? []) + (eBirdNames[record.id]?.checklistNames ?? [])
            + [eBirdNames[record.id]?.code.flatMap { commonNames[$0] } ?? ""]
        return names.joined(separator: " ")
    }
    /// Species whose name, in any of those, contains the term: the works wall searches birds this way, as the atlas does.
    func taxonIDs(matchingName term: String) -> Set<UUID> {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        return Set(records.filter { searchableNames($0).localizedCaseInsensitiveContains(term) }.map(\.taxon.id))
    }
    var filtered: [LifeDexCardRecord] {
        let state = state, iucn = IUCNSync.shared.revision
        if let cache = filteredCache, cache.revision == derivedRevision, cache.iucn == iucn, cache.state == state { return cache.value }
        let value = computeFiltered(state)
        filteredCache = (derivedRevision, iucn, state, value)
        return value
    }
    private func computeFiltered(_ state: LifeDexBrowsingState) -> [LifeDexCardRecord] {
        cards.filter { card in
            guard state.search.isEmpty || searchableNames(card).localizedCaseInsensitiveContains(state.search) else { return false }
            return matches(card, state)
        }.sorted { a, b in
            func compare<T: Comparable>(_ left: T, _ right: T) -> Bool { state.direction == .ascending ? left < right : left > right }
            func text(_ value: String) -> String { value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
            switch state.sort {
            case .number:
                if let person = numberingPerson {
                    let left = a.number(personID: person.id), right = b.number(personID: person.id)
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
                if let person = numberingPerson, let x = a.number(personID: person.id), let y = b.number(personID: person.id), x != y { return x < y }
            }
            return (a.taxon.fields.scientificName, a.id.uuidString) < (b.taxon.fields.scientificName, b.id.uuidString)
        }
    }
    var visible: [LifeDexCardRecord] { Array(filtered.prefix(state.visibleCount)) }
    /// The species' kept IUCN category, if any; read from the background batch's results.
    func iucnCategory(_ record: LifeDexCardRecord) -> String? { IUCNSync.shared.categories[record.taxon.fields.scientificName] }
    private func iucnSeverity(_ record: LifeDexCardRecord) -> Int? { iucnCategory(record).flatMap(IUCNStatus.severity) }
    /// The page shows species with a picture as cards first, then the rest as a list; the list view keeps one sequence.
    func hasPicture(_ record: LifeDexCardRecord) -> Bool { record.representativePhoto != nil || originalCover(record) != nil }
    /// The original standing in for a species' photo while it has no finished one, in the same member order.
    func originalCover(_ record: LifeDexCardRecord) -> OriginalCover? {
        guard record.representativePhoto == nil else { return nil }
        for entry in record.entries.sorted(by: LifeDexMemberOrder.precedes) { if let cover = originalCovers[entry.owner.id]?[record.id] { return cover } }
        return nil
    }
    /// How many of these species have a finished photo (the rest of `hasPicture` show an original).
    func worksCount(_ records: [LifeDexCardRecord]) -> Int { records.filter { $0.representativePhoto != nil }.count }
    var pictured: [LifeDexCardRecord] { filtered.filter(hasPicture) }
    var unpictured: [LifeDexCardRecord] { filtered.filter { !hasPicture($0) } }
    /// The order on screen, which arrow keys follow.
    var ordered: [LifeDexCardRecord] { pictured + unpictured }

    // MARK: Filters

    private func sighting(_ card: LifeDexCardRecord) -> LifeDexSightings? { sightings(of: card) }
    /// eBird's position by species code, else by scientific name for species whose code is not known.
    private func sequence(_ card: LifeDexCardRecord) -> Double? {
        eBirdNames[card.id]?.code.flatMap { taxonomy[$0]?.sequence } ?? sequenceByName[card.taxon.fields.scientificName.lowercased()]
    }
    private enum FilterKind { case region, year, taxon }
    private func matches(_ card: LifeDexCardRecord, _ state: LifeDexBrowsingState, ignoring: FilterKind? = nil) -> Bool {
        let l = card.taxon.fields.lineage
        if ignoring != .region, let region = state.region, sighting(card)?.regions.contains(region) != true { return false }
        if ignoring != .year, let year = state.year, sighting(card)?.years.contains(year) != true { return false }
        if ignoring != .taxon, let order = state.order, l.orderName != order { return false }
        if ignoring != .taxon, let family = state.family, l.family != family { return false }
        return true
    }
    /// Species a menu counts from: everything the other filters leave, so each count says what choosing it would show.
    private func pool(ignoring kind: FilterKind) -> [LifeDexCardRecord] {
        let state = state
        return cards.filter { matches($0, state, ignoring: kind) }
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
        return years.sorted { $0.key > $1.key }.map { LifeDexFilterOption(id: $0.key, title: $0.key + " 年", count: $0.value) }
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
    var regionTitle: String? { state.region.map { $0.contains("-") ? OutingRegions.provinceName($0) : OutingRegions.countryName($0) } }
    var taxonTitle: String? { state.family.map(familyName) ?? state.order.map(orderName) }
    /// The order in Chinese when it is one of the bird orders, else its scientific name.
    func orderName(_ scientific: String) -> String { LifeDexOrderNames.chinese[scientific] ?? scientific }
    /// The family in Chinese from the fixed list; eBird's own family names are English only, so they are not used.
    func familyName(_ scientific: String) -> String { LifeDexFamilyNames.chinese[scientific] ?? scientific }
    func setTaxon(_ id: String?) {
        update(resetPage: true) { value in
            if let id, id.hasPrefix("family:") { value.family = String(id.dropFirst(7)); value.order = nil }
            else { value.order = id; value.family = nil }
        }
    }

    /// A name in the preferred language when the library has none: the one on the person's own checklists
    /// (as outings show it), else eBird's list. English always comes from the library.
    func localName(_ id: UUID, language: NameLanguage) -> String? {
        guard language != .english, let names = eBirdNames[id] else { return nil }
        return names.checklistNames.first { $0.unicodeScalars.contains { $0.value >= 0x2E80 } } ?? names.code.flatMap { commonNames[$0] }
    }
    /// eBird's name in the chosen language for a scientific name, as a file wrote it (English comes from the file or library).
    func localName(scientific: String, language: NameLanguage) -> String? {
        guard language != .english, let code = codeByScientific[scientific.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] else { return nil }
        return commonNames[code]
    }
    /// The species' own page on eBird, or eBird itself when its code is not known; nil for a species that is not eBird's.
    func eBirdPage(_ taxon: Taxon) -> URL? {
        let known = eBirdNames[taxon.id]
        guard known != nil || taxon.fields.lineage.className == "Aves" else { return nil }
        let code = known?.code ?? codeByScientific[taxon.fields.scientificName.lowercased()]
        return Self.eBirdPage(code: code)
    }
    nonisolated static func eBirdPage(code: String?) -> URL? {
        // The code goes into an address: letters and digits only, as eBird's are.
        guard let code, !code.isEmpty, code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return URL(string: "https://ebird.org") }
        return URL(string: "https://ebird.org/species/" + code)
    }
    func names(_ taxon: Taxon, preference: SpeciesNamePreference) -> SpeciesNamePresentation {
        SpeciesNamePresentation(taxon.fields, preference: preference, fallback: localName(taxon.id, language: preference.language()))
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
    func clearFilters() { update(resetPage: true) { value in value.region = nil; value.year = nil; value.order = nil; value.family = nil } }
    /// The whole atlas from the top, no species open: nothing filtered or searched away, in the order last chosen.
    func showAll() {
        clearFilters()
        update(resetPage: true) { $0.search = ""; $0.selectedID = nil; $0.path = [] }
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
        records = []; initialized = [:]; people = []; aliases = [:]; eBirdNames = [:]; error = nil; request = UUID(); loadedFor = nil
        if let data = UserDefaults.standard.data(forKey: preferencesKey(root)), let saved = try? JSONDecoder().decode([UUID: LifeDexBrowsingState].self, from: data) { browsing = saved }
        else { browsing = [:] }
    }
    /// What the cards were last read for: the library, its members and the library's change stamp at the time.
    private var loadedFor: String?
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
            let reviews = overview.reviews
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
            for outing in outings {
                let places = [OutingRegions.country(outing), OutingRegions.province(outing)].compactMap { $0 }
                let year = String(outing.date.prefix(4)), month = String(outing.date.prefix(7))
                perYear[outing.person.id, default: [:]][year, default: LifeDexOutingYear()].outings += 1
                // 份完整清单: the complete checklists themselves, not the outings that have one.
                perYear[outing.person.id, default: [:]][year, default: LifeDexOutingYear()].complete += outing.completeChecklistCount
                for taxon in Set(outing.species.compactMap(\.taxonID)) {
                    seen[outing.person.id, default: [:]][taxon, default: LifeDexSightings()].years.insert(year)
                    seen[outing.person.id, default: [:]][taxon, default: LifeDexSightings()].months.insert(month)
                    seen[outing.person.id, default: [:]][taxon, default: LifeDexSightings()].regions.formUnion(places)
                }
            }
            sightings = seen; outingYears = perYear
            waitingCount = overview.waitingTaxonIDs.count
            records = overview.joint.map { LifeDexCardRecord(taxon: $0.taxon, entries: $0.personalEntries) }
            initialized = status; aliases = names
            // New species (at launch or after an import) get their IUCN status in one batch, in the background.
            let offline = (try? await store.taxonomySyncSettings().offlineOnly) ?? false
            IUCNSync.shared.update(names: records.map(\.taxon.fields.scientificName), offline: offline)
            reviewCount = Set(reviews.map { ($0.evidenceKind?.rawValue ?? "taxon") + ($0.recordID?.uuidString ?? $0.taxonID?.uuidString ?? $0.id) }).count
            loadedFor = key
        } catch { if token == request, !Task.isCancelled { self.error = error.localizedDescription; loadedFor = nil } }
        await refreshOriginalCovers(store: store)
    }

    /// For each member's species with no finished photo, picks the confirmed original to show: the most Lightroom stars
    /// (read from the .xmp beside it), then the best measured photo of the bird (kept by the outings page), then the one
    /// the model was surest of, then the latest taken, among those whose file is there now and whose bird can be found. Only reads the
    /// originals folders; read again whenever the atlas is read, so stars set since and folders plugged in count.
    func refreshOriginalCovers(store: LibraryStore) async {
        var wanted: [UUID: Set<UUID>] = [:], roots: [UUID: URL] = [:]
        for record in records where record.representativePhoto == nil {
            for entry in record.entries { wanted[entry.owner.id, default: []].insert(record.id) }
        }
        for person in wanted.keys { if let root = originalsRoot(person) { roots[person] = root } }
        guard !roots.isEmpty, let confirmed = try? await store.confirmedOriginals(personIDs: Array(roots.keys)) else {
            if !originalCovers.isEmpty { originalCovers = [:] }
            return
        }
        let candidates = confirmed.filter { wanted[$0.personID]?.contains($0.taxonID) ?? false }
        // What the outings page found in these originals: the bird's place and how good each photo of it is.
        var hints: [UUID: [String: OriginalCoverHint]] = [:], caches: [UUID: OriginalsCache] = [:]
        for (person, root) in roots {
            let paths = candidates.filter { $0.personID == person }.map(\.path)
            let cache = OriginalsCache.shared(root: root); caches[person] = cache
            hints[person] = await cache.coverHints(paths: paths)
        }
        let known = hints
        let found = await Task.detached(priority: .utility) { () -> (covers: [UUID: [UUID: OriginalCover]], frames: [(person: UUID, path: String, area: CGRect, frame: CGRect?)]) in
            func url(_ original: ConfirmedOriginal) -> URL? { roots[original.personID].map { $0.appendingPathComponent(original.path) } }
            func hint(_ original: ConfirmedOriginal) -> OriginalCoverHint? { known[original.personID]?[original.path] }
            let marks = XMPRating.marks(for: candidates.compactMap(url))
            var result: [UUID: [UUID: OriginalCover]] = [:], frames: [(person: UUID, path: String, area: CGRect, frame: CGRect?)] = []
            for (key, group) in Dictionary(grouping: candidates, by: { [$0.personID, $0.taxonID] }) {
                let ranked = ConfirmedOriginal.ranked(group, rating: { original in
                    guard let file = url(original), let mark = marks[file]?.meaning else { return nil }
                    return mark.flag == .rejected ? -1 : mark.rating
                }, quality: { hint($0)?.score }, confidence: { hint($0)?.confidence }, exists: { original in url(original).map { FileManager.default.fileExists(atPath: $0.path) } ?? false })
                // Framed on the bird itself, looked for near where the model read it. A photo not read yet (its outing
                // not processed on this Mac), or where the bird cannot be found, gives way to the next best; a few are
                // looked at, and with none the species shows no original rather than a picture without its bird.
                var looks = 0
                for original in ranked {
                    guard let file = url(original), let area = hint(original)?.area else { continue }
                    var frame = hint(original)?.frame
                    if frame == nil {
                        guard looks < 3 else { break }
                        looks += 1
                    }
                    if frame == nil, let looked = BirdIdentifier.birdFrame(at: file, around: area) {
                        frames.append((original.personID, original.path, area, looked.frame))
                        frame = .some(looked.frame.map { CGRect(x: $0.minX / looked.size.width, y: $0.minY / looked.size.height,
                                                                width: $0.width / looked.size.width, height: $0.height / looked.size.height) })
                    }
                    if let bird = frame ?? nil, let size = hint(original)?.size {
                        result[key[0], default: [:]][key[1]] = OriginalCover(originalID: original.originalID, url: file, subject: bird, size: size); break
                    }
                }
            }
            return (result, frames)
        }.value
        let covers = found.covers
        if !found.frames.isEmpty {
            for item in found.frames { await caches[item.person]?.record(frame: item.frame, area: item.area, path: item.path) }
            for cache in caches.values { try? await cache.save() }
        }
        if covers != originalCovers { originalCovers = covers }
    }
    private func preferencesKey(_ root: URL) -> String { "lifedex.browsing.v3." + (libraryID?.uuidString ?? "") + "." + root.standardizedFileURL.path }
    private func persist() { if let root, let data = try? JSONEncoder().encode(browsing) { UserDefaults.standard.set(data, forKey: preferencesKey(root)) } }
}
