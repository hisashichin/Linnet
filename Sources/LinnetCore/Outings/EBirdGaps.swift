import Foundation

/// What a person's photos show that eBird does not have yet: outings made from photos, which have no checklist, and birds
/// confirmed in photos that the day's checklist lacks. The person enters them on eBird; importing the list again settles them.
public struct EBirdGaps: Equatable, Sendable {
    public struct Species: Equatable, Sendable, Identifiable {
        public let taxonID: UUID
        public let taxon: TaxonFields
        public let ebirdCode: String?
        public var id: UUID { taxonID }
    }
    public struct Item: Equatable, Sendable, Identifiable {
        public let outing: Outing
        /// Birds the checklist lacks; none for an outing without one.
        public let missing: [Species]
        public let originals: Int
        public let works: Int
        /// Pictures nobody has named yet: noted now, the list on eBird would be short.
        public let unnamed: Int
        /// What saying "not this one" is kept under: the outing made from photos, or each bird of a checklist by itself, so
        /// another one found there later is asked about.
        public let keys: [String]
        public var id: String { keys.first ?? "" }
    }
    /// Without a checklist, newest first.
    public var unlisted: [Item] = []
    /// With one that lacks some of the birds, newest first.
    public var incomplete: [Item] = []
    /// How many were left out because the person said so.
    public var dismissed = 0
    public var count: Int { unlisted.count + incomplete.count }
    /// What one outing lacks on eBird, if anything.
    public func item(_ outing: OutingKey) -> Item? { unlisted.first { $0.outing.id == outing } ?? incomplete.first { $0.outing.id == outing } }
    public init() {}

    /// The days whose photos have to be read one by one to find these: those of outings made from photos, and those with a bird,
    /// named in an original or a finished photo, that no checklist of its outing's day has. `decided`: `decidedSpecies`.
    public static func days(outings: [Outing], originals: [(photo: OriginalPhoto, outing: OutingKey?)], works: [OutingKey: [OutingWork]], decided: [String: Set<UUID>]) -> Set<String> {
        var days: [OutingKey: Set<String>] = [:]
        for item in originals { if let key = item.outing, let day = OriginalIdentity(item.photo)?.capturedAt.prefix(10) { days[key, default: []].insert(String(day)) } }
        let listed = Dictionary(grouping: outings.filter { $0.fromPhotos == nil }, by: \.date).mapValues { Set($0.flatMap(\.species).compactMap(\.taxonID)) }
        return outings.reduce(into: []) { result, outing in
            let mine = days[outing.id] ?? [], list = listed[outing.date] ?? []
            guard !mine.isEmpty else { return }
            if outing.fromPhotos != nil || (works[outing.id] ?? []).contains(where: { $0.species.contains { !list.contains($0.taxonID) } }) { result.formUnion(mine) }
            else { result.formUnion(mine.filter { !(decided[$0] ?? []).isSubset(of: list) }) }
        }
    }

    /// `originals` with the outing each went to, `works` by outing, as the outings page sorts them; `decisions` are what the
    /// originals were named as. `dismissed`: the keys said to be left alone.
    public static func find(outings: [Outing], originals: [(photo: OriginalPhoto, outing: OutingKey?)], works: [OutingKey: [OutingWork]],
                            decisions: [OriginalIdentity: [OriginalDecision]], dismissed: Set<String> = []) -> EBirdGaps {
        var photos: [OutingKey: [OriginalPhoto]] = [:], result = EBirdGaps()
        for item in originals { if let key = item.outing { photos[key, default: []].append(item.photo) } }
        // A bird noted on another list of that day at that place is on eBird already.
        struct Spot: Hashable { let person: UUID, date: String, place: String }
        func spot(_ outing: Outing) -> Spot { Spot(person: outing.id.personID, date: outing.date, place: outing.id.place) }
        let listed = Dictionary(grouping: outings.filter { $0.fromPhotos == nil }, by: spot).mapValues { $0.flatMap(\.species) }
        func named(_ photo: OriginalPhoto) -> [OriginalDecision] { OriginalIdentity(photo).flatMap { decisions[$0] } ?? [] }
        for outing in outings.sorted(by: { ($0.date, $0.startTime ?? "", $0.id.checklist) > ($1.date, $1.startTime ?? "", $1.id.checklist) }) {
            let mine = photos[outing.id] ?? [], finished = works[outing.id] ?? []
            guard !mine.isEmpty || !finished.isEmpty else { continue }
            func item(_ missing: [Species], _ keys: [String]) -> Item {
                // A finished photo whose original is here is that picture again.
                let index = WorkOriginals(mine, of: finished), alone = finished.filter { index.original(of: $0) == nil }
                return Item(outing: outing, missing: missing, originals: mine.count, works: finished.count,
                            unnamed: mine.filter { named($0).isEmpty }.count + alone.filter { !$0.isNamed }.count, keys: keys)
            }
            if let made = outing.fromPhotos {
                let key = "outing|" + made.id.uuidString
                if dismissed.contains(key) { result.dismissed += 1; continue }
                // Nothing to enter yet: its photos are named first.
                guard outing.species.contains(where: { $0.uncountedAs == nil }) else { continue }
                result.unlisted.append(item([], [key]))
                continue
            }
            guard !outing.checklists.isEmpty else { continue }
            var seen: [UUID: Species] = [:]
            for decision in mine.flatMap(named) { if let id = decision.taxonID, let taxon = decision.taxon { seen[id] = Species(taxonID: id, taxon: taxon, ebirdCode: decision.ebirdCode) } }
            for species in finished.flatMap(\.species) { seen[species.taxonID] = Species(taxonID: species.taxonID, taxon: species.taxon, ebirdCode: species.ebirdCode) }
            guard !seen.isEmpty else { continue }
            let list = listed[spot(outing)] ?? [], ids = Set(list.compactMap(\.taxonID)), codes = Set(list.compactMap(\.ebirdCode)), names = Set(list.map { EBirdTaxonomyReference.nameKey($0.scientificName) })
            let absent = seen.values.filter { species in
                !ids.contains(species.taxonID) && !(species.ebirdCode.map(codes.contains) ?? false) && !names.contains(EBirdTaxonomyReference.nameKey(species.taxon.scientificName))
            }.sorted { ($0.taxon.scientificName, $0.taxonID.uuidString) < ($1.taxon.scientificName, $1.taxonID.uuidString) }
            func key(_ species: Species) -> String { ["species", outing.date, outing.id.place, outing.id.checklist, species.taxonID.uuidString].joined(separator: "|") }
            let open = absent.filter { !dismissed.contains(key($0)) }
            if open.isEmpty { if !absent.isEmpty { result.dismissed += 1 }; continue }
            result.incomplete.append(item(open, open.map(key)))
        }
        return result
    }
}

/// The gaps a member said to leave alone, kept in `library_metadata` with the library.
extension LibraryStore {
    private static func gapsKey(_ person: UUID) -> String { "ebird.gaps.dismissed.v1." + person.uuidString }
    public func dismissedEBirdGaps(personID: UUID) throws -> Set<String> { try keptSet(Self.gapsKey(personID)) }
    public func setDismissedEBirdGaps(_ keys: Set<String>, personID: UUID) throws { try keepSet(keys, Self.gapsKey(personID)) }
}
