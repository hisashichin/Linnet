import Foundation

public struct OriginalGroup: Equatable, Sendable, Identifiable {
    public let photos: [OriginalPhoto]
    /// The photo that shows the suggested species best, and where in it.
    public let cover: OriginalPhoto
    public let coverRegion: CGRect?
    /// Best first; the score is the clearest one in the burst.
    public let candidates: [BirdCandidate]
    /// Set when a person has decided these photos.
    public let decision: OriginalDecision?
    /// The rest of the burst, where a filter or a look at the picks shows only some of it.
    public let leftOut: [OriginalPhoto]
    /// A photo with two species sits in two groups, one under each.
    public var id: String { photos[0].id + (decision.map { "|" + ($0.taxonID?.uuidString ?? "not-bird") } ?? "") }
    public var suggestion: BirdCandidate? { candidates.first }
    /// Finished photos, which have no original here.
    public var isWork: Bool { photos[0].workID != nil }
    public init(photos: [OriginalPhoto], cover: OriginalPhoto, coverRegion: CGRect?, candidates: [BirdCandidate], decision: OriginalDecision?, leftOut: [OriginalPhoto] = []) {
        self.photos = photos; self.cover = cover; self.coverRegion = coverRegion; self.candidates = candidates; self.decision = decision; self.leftOut = leftOut
    }
}

public struct OutingSpeciesRow: Equatable, Sendable, Identifiable {
    public enum Status: Equatable, Sendable { case both, photoOnly, listOnly }
    public let id: String
    public let species: OutingSpecies?
    public let label: BirdSpeciesLabel?
    /// The decided species when it is on no checklist and the model has no class for it.
    public let decidedTaxon: TaxonFields?
    public let groups: [OriginalGroup]
    /// Finished photos made from these originals.
    public let workIDs: [UUID]
    /// Finished photos named as this species whose original is not here, oldest first.
    public let loneWorkIDs: [UUID]
    public var status: Status { species == nil ? .photoOnly : groups.isEmpty && loneWorkIDs.isEmpty ? .listOnly : .both }
    /// Only finished photos show it: there is nothing to confirm or pick.
    public var hasOnlyWorks: Bool { groups.isEmpty && !loneWorkIDs.isEmpty }
    /// A person said at least one photo shows it.
    public var isConfirmed: Bool { decidedCount > 0 || !loneWorkIDs.isEmpty }
    public var photoCount: Int { groups.reduce(0) { $0 + $1.photos.count } }
    public var decidedCount: Int { groups.filter { $0.decision != nil }.reduce(0) { $0 + $1.photos.count } }
    public var openGroups: [OriginalGroup] { groups.filter { $0.decision == nil } }
    /// Every picture of the species, finished photos without an original too, and those of them a person has named.
    public var pictureCount: Int { photoCount + loneWorkIDs.count }
    public var namedCount: Int { decidedCount + loneWorkIDs.count }
    /// Bursts of originals, which are picked from; finished photos are not.
    public var originalGroups: [OriginalGroup] { groups.filter { !$0.isWork } }
}

/// Compares one checklist with what the photos appear to show. Suggestions only, except where a person has decided.
public struct OutingReview: Equatable, Sendable {
    public let rows: [OutingSpeciesRow]
    public let undecided: [OriginalGroup]
    public let notBirds: [OriginalGroup]
    public let pending: Int
    /// Finished works among these originals, whether or not their species is settled.
    public let workIDs: Set<UUID>
    /// Finished photos of the outing without an original here, oldest first.
    public let loneWorks: [OutingWork]
    public var workCount: Int { workIDs.count + loneWorks.count }
    /// Those nobody has named yet.
    public var unnamedWorkIDs: [UUID] { loneWorks.filter { !$0.isNamed }.map(\.photoID) }
    /// What each photo was read as here, so that the place shown is the place that was judged.
    public let identifications: [String: BirdIdentification]
    /// Photos with at least one decision, each counted once however many species it shows.
    public let decidedPhotoCount: Int
    public func rows(_ status: OutingSpeciesRow.Status) -> [OutingSpeciesRow] { rows.filter { $0.status == status } }
    /// Species a person confirmed in photos that the checklist does not have. Nothing is added to the checklist here.
    public var missingFromChecklist: [OutingSpeciesRow] { rows.filter { $0.species == nil && $0.isConfirmed } }
    /// Species a person confirmed in photos, on the checklist or not; those only listed have none here.
    public var confirmedSpeciesCount: Int { rows.filter(\.isConfirmed).count }
    /// The originals decided and the finished photos named, each picture once.
    public var decidedCount: Int { decidedPhotoCount + loneWorks.filter(\.isNamed).count }
    /// Those of them a person said show no bird.
    public var notBirdCount: Int { notBirds.filter { $0.decision != nil }.reduce(0) { $0 + $1.photos.count } + loneWorks.filter { $0.species.isEmpty && $0.isNonBird }.count }
    /// All that waits for a person, in the order the desk takes it; what may not be a bird waits like the rest, and comes last.
    public var openGroups: [OriginalGroup] { rows.flatMap(\.openGroups) + undecided + notBirds.filter { $0.decision == nil } }
    /// The species these photos were read as, for bursts that come without: those decided, and those put together for picking.
    public func candidates(of photos: [OriginalPhoto]) -> [BirdCandidate] { Self.ranked(photos.compactMap { identifications[$0.id] }).prefix(5).map(\.candidate) }

    /// Best first: every photo of a burst counts by how well its bird was seen; the score is the clearest one.
    private static func ranked(_ read: [BirdIdentification]) -> [(candidate: BirdCandidate, total: Double)] {
        var totals: [Int: Double] = [:], clearest: [Int: BirdCandidate] = [:]
        for result in read {
            for candidate in result.candidates {
                totals[candidate.id, default: 0] += candidate.weight * result.visibility
                if candidate.score > clearest[candidate.id]?.score ?? -1 { clearest[candidate.id] = candidate }
            }
        }
        return totals.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }.compactMap { id, total in clearest[id].map { ($0, total) } }
    }

    /// The same review with its species where they stood in `earlier`: those with photos keep their places, whatever their
    /// numbers are now, and those that have photos only now come after them. While photos are being identified the numbers
    /// change every few seconds, and a card that changed places under the pointer was another bird by the time it was clicked.
    public func keepingOrder(of earlier: OutingReview) -> OutingReview {
        func pictured(_ row: OutingSpeciesRow) -> Bool { row.photoCount > 0 || row.hasOnlyWorks }
        let places = Dictionary(earlier.rows.filter(pictured).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let stood = rows.filter { pictured($0) && places[$0.id] != nil }.sorted { places[$0.id]! < places[$1.id]! }
        let others = rows.filter { !pictured($0) || places[$0.id] == nil }
        return OutingReview(rows: stood + others, undecided: undecided, notBirds: notBirds, pending: pending, workIDs: workIDs, loneWorks: loneWorks,
                            identifications: identifications, decidedPhotoCount: decidedPhotoCount)
    }

    /// `works` are the outing's finished photos, as `WorksSorter` found them; `workPhotos` those of them nobody has named, as
    /// photos to look at. Where one has no original here, it is judged like one, in bursts of its own, until it is named.
    public static func build(species: [OutingSpecies], photos: [OriginalPhoto], readings: [String: BirdPhotoReading],
                             labels: [BirdSpeciesLabel], region: BirdRegion? = nil, works: [OutingWork] = [], workPhotos: [UUID: OriginalPhoto] = [:],
                             decisions: [OriginalIdentity: [OriginalDecision]] = [:]) -> OutingReview {
        let byCode = Dictionary(labels.map { ($0.ebirdCode, $0) }, uniquingKeysWith: { a, _ in a })
        let byName = Dictionary(labels.map { (EBirdTaxonomyReference.nameKey($0.scientificName), $0) }, uniquingKeysWith: { a, _ in a })
        func label(code: String?, name: String) -> BirdSpeciesLabel? { code.flatMap { byCode[$0] } ?? byName[EBirdTaxonomyReference.nameKey(name)] }
        var listed: [Int: OutingSpecies] = [:]
        for item in species { if let label = label(code: item.ebirdCode, name: item.scientificName) { listed[label.index] = item } }
        let outing = Set(listed.keys.map { labels[$0].ebirdCode })
        let byTaxon = Dictionary(species.compactMap { item in item.taxonID.map { ($0, item) } }, uniquingKeysWith: { a, _ in a })
        var matched: [Int: [OriginalGroup]] = [:], undecided: [OriginalGroup] = [], notBirds: [OriginalGroup] = [], pending = 0, seen: [String: BirdIdentification] = [:], decidedPhotos = 0
        // Decided species that share neither a checklist entry nor a model class.
        var listOnlyDecided: [String: [OriginalGroup]] = [:], elsewhere: [UUID: (TaxonFields, [OriginalGroup])] = [:]
        // Every export of these originals, matched by the same rule that carries their species over.
        let originals = WorkOriginals(photos, of: works), madeFrom = Dictionary(grouping: works) { originals.original(of: $0)?.id }
        // The others stand by themselves, each under the species it was named as.
        let lone = (madeFrom[nil] ?? []).sorted(by: OutingWork.earlier)
        for shots in OutingPlacer.bursts(photos) + OutingPlacer.bursts(lone.compactMap { $0.isNamed ? nil : workPhotos[$0.photoID] }) {
            var decided: [UUID?: [OriginalPhoto]] = [:], kept: [UUID?: OriginalDecision] = [:], burst: [OriginalPhoto] = []
            for photo in shots {
                let list = photo.workID == nil ? OriginalIdentity(photo).flatMap { decisions[$0] } ?? [] : []
                if list.isEmpty { burst.append(photo); continue }
                decidedPhotos += 1
                for decision in list { decided[decision.taxonID, default: []].append(photo); kept[decision.taxonID] = decision }
            }
            for (taxonID, list) in decided {
                let decision = kept[taxonID]!, code = decision.ebirdCode, name = decision.taxon?.scientificName ?? ""
                let wanted = label(code: code, name: name)
                let best = list.compactMap { photo in readings[photo.id].flatMap { $0.resolve(labels: labels, region: region, outing: outing.union(wanted.map { [$0.ebirdCode] } ?? [])) }.map { (photo, $0) } }
                    .max { ($0.1.candidates.first?.score ?? 0) * (0.2 + $0.1.birdConfidence) < ($1.1.candidates.first?.score ?? 0) * (0.2 + $1.1.birdConfidence) }
                // Judged where the species decided was seen; its candidates still say of it only what the checklist does.
                for photo in list where seen[photo.id] == nil { seen[photo.id] = readings[photo.id]?.resolve(labels: labels, region: region, outing: outing.union(wanted.map { [$0.ebirdCode] } ?? []))?.recorded(outing) }
                let group = OriginalGroup(photos: list, cover: best?.0 ?? list[list.count / 2], coverRegion: best?.1.region, candidates: [], decision: decision)
                guard let taxonID, let taxon = decision.taxon else { notBirds.append(group); continue }
                if let item = byTaxon[taxonID] {
                    if let index = listed.first(where: { $0.value.id == item.id })?.key { matched[index, default: []].append(group) } else { listOnlyDecided[item.id, default: []].append(group) }
                } else if let wanted { matched[wanted.index, default: []].append(group) }
                else { elsewhere[taxonID, default: (taxon, [])].1.append(group) }
            }
            guard !burst.isEmpty else { continue }
            let all = burst.compactMap { photo in readings[photo.id].flatMap { $0.resolve(labels: labels, region: region, outing: outing) }.map { (photo, $0) } }
            if burst[0].workID == nil { pending += burst.count - all.count }
            for (photo, result) in all { seen[photo.id] = result }
            // Where a person has shown the bird, the searches that missed it have no say.
            let pointed = all.filter { readings[$0.0.id]?.isPointed == true }, read = pointed.isEmpty ? all : pointed
            guard !read.isEmpty else { undecided.append(OriginalGroup(photos: burst, cover: burst[burst.count / 2], coverRegion: nil, candidates: [], decision: nil)); continue }
            let ranked = Self.ranked(read.map(\.1)), top = ranked.first?.candidate.id
            let showing = read.filter { $0.1.candidates.first?.id == top }
            let best = showing.max { $0.1.candidates[0].score * (0.2 + $0.1.birdConfidence) < $1.1.candidates[0].score * (0.2 + $1.1.birdConfidence) }
            let cover = best ?? read[read.count / 2]
            let group = OriginalGroup(photos: burst, cover: cover.0, coverRegion: cover.1.region, candidates: ranked.prefix(5).map(\.candidate), decision: nil)
            let others = read.filter { if case .probablyNotBird = $0.1.presence { return true }; return false }.count
            if pointed.isEmpty, others * 2 >= read.count, !read.contains(where: { $0.1.presence == .likely }) { notBirds.append(group); continue }
            guard let top, let best else { undecided.append(group); continue }
            let recorded = listed[top] != nil, score = best.1.candidates[0].score
            let clear = ranked.count < 2 || ranked[0].total > ranked[1].total * 2
            let strong = recorded ? score >= 0.3 : score >= 0.8 && showing.contains { $0.1.presence == .likely }
            if clear, strong { matched[top, default: []].append(group) } else { undecided.append(group) }
        }
        func workIDs(of photos: [OriginalPhoto]) -> [UUID] {
            var seen = Set<UUID>()
            return photos.flatMap { madeFrom[$0.id] ?? [] }.map(\.photoID).filter { seen.insert($0).inserted }
        }
        func workIDs(_ groups: [OriginalGroup]) -> [UUID] { workIDs(of: groups.flatMap(\.photos)) }
        var loneIn: [String: [UUID]] = [:], loneTaxa: [Int: TaxonFields] = [:]
        for work in lone {
            for named in work.species {
                let wanted = label(code: named.ebirdCode, name: named.taxon.scientificName), row: String
                if let item = byTaxon[named.taxonID] ?? wanted.flatMap({ listed[$0.index] }) { row = "list:" + item.id }
                else if let wanted { row = "photo:" + wanted.ebirdCode; matched[wanted.index, default: []] += []; loneTaxa[wanted.index] = named.taxon }
                else { row = "taxon:" + named.taxonID.uuidString; elsewhere[named.taxonID, default: (named.taxon, [])].1 += [] }
                loneIn[row, default: []].append(work.photoID)
            }
        }
        // What still needs a look comes first.
        func sorted(_ groups: [OriginalGroup]) -> [OriginalGroup] {
            groups.sorted { a, b in (a.decision == nil ? 1 : 0, a.suggestion?.score ?? 0, b.id) > (b.decision == nil ? 1 : 0, b.suggestion?.score ?? 0, a.id) }
        }
        let listedIDs = Dictionary(listed.map { ($0.value.id, $0.key) }, uniquingKeysWith: { a, _ in a })
        var rows = species.map { item -> OutingSpeciesRow in
            let index = listedIDs[item.id], groups = sorted((index.flatMap { matched[$0] } ?? []) + (listOnlyDecided[item.id] ?? []))
            return OutingSpeciesRow(id: "list:" + item.id, species: item, label: index.map { labels[$0] }, decidedTaxon: nil, groups: groups, workIDs: workIDs(groups), loneWorkIDs: loneIn["list:" + item.id] ?? [])
        }
        rows += matched.filter { listed[$0.key] == nil }.map { index, groups in
            OutingSpeciesRow(id: "photo:" + labels[index].ebirdCode, species: nil, label: labels[index], decidedTaxon: groups.lazy.compactMap { $0.decision?.taxon }.first ?? loneTaxa[index], groups: sorted(groups), workIDs: workIDs(groups),
                             loneWorkIDs: loneIn["photo:" + labels[index].ebirdCode] ?? [])
        }
        rows += elsewhere.map { id, value in OutingSpeciesRow(id: "taxon:" + id.uuidString, species: nil, label: nil, decidedTaxon: value.0, groups: sorted(value.1), workIDs: workIDs(value.1), loneWorkIDs: loneIn["taxon:" + id.uuidString] ?? []) }
        // Most photos first, then those only finished photos show, most of them first; as many (or none), in the checklist's
        // order, and what is not on it after, by name.
        let places = Dictionary(species.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        func place(_ row: OutingSpeciesRow) -> (Int, Int, Int, String) {
            let shot = row.originalGroups.reduce(0) { $0 + $1.photos.count }
            return (-shot, shot == 0 ? -row.pictureCount : 0, row.species.flatMap { places[$0.id] } ?? .max, row.label?.scientificName ?? row.species?.scientificName ?? row.decidedTaxon?.scientificName ?? "")
        }
        rows.sort { place($0) < place($1) }
        let allWorks = Set(workIDs(of: photos))
        return OutingReview(rows: rows, undecided: undecided, notBirds: notBirds, pending: pending, workIDs: allWorks, loneWorks: lone, identifications: seen, decidedPhotoCount: decidedPhotos)
    }
}
