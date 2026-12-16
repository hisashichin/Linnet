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
    /// A photo with two species sits in two groups, one under each.
    public var id: String { photos[0].id + (decision.map { "|" + ($0.taxonID?.uuidString ?? "not-bird") } ?? "") }
    public var suggestion: BirdCandidate? { candidates.first }
    public init(photos: [OriginalPhoto], cover: OriginalPhoto, coverRegion: CGRect?, candidates: [BirdCandidate], decision: OriginalDecision?) {
        self.photos = photos; self.cover = cover; self.coverRegion = coverRegion; self.candidates = candidates; self.decision = decision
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
    public let workIDs: [UUID]
    public var status: Status { species == nil ? .photoOnly : groups.isEmpty ? .listOnly : .both }
    public var photoCount: Int { groups.reduce(0) { $0 + $1.photos.count } }
    public var decidedCount: Int { groups.filter { $0.decision != nil }.reduce(0) { $0 + $1.photos.count } }
    public var openGroups: [OriginalGroup] { groups.filter { $0.decision == nil } }
}

/// Compares one checklist with what the photos appear to show. Suggestions only, except where a person has decided.
public struct OutingReview: Equatable, Sendable {
    public let rows: [OutingSpeciesRow]
    public let undecided: [OriginalGroup]
    public let notBirds: [OriginalGroup]
    public let pending: Int
    /// Finished works among these originals, whether or not their species is settled.
    public let workIDs: Set<UUID>
    /// What each photo was read as here, so that the place shown is the place that was judged.
    public let identifications: [String: BirdIdentification]
    /// Photos with at least one decision, each counted once however many species it shows.
    public let decidedPhotoCount: Int
    public func rows(_ status: OutingSpeciesRow.Status) -> [OutingSpeciesRow] { rows.filter { $0.status == status } }
    /// Species a person confirmed in photos that the checklist does not have. Nothing is added to the checklist here.
    public var missingFromChecklist: [OutingSpeciesRow] { rows.filter { $0.species == nil && $0.decidedCount > 0 } }
    public var decidedCount: Int { decidedPhotoCount }

    public static func build(species: [OutingSpecies], photos: [OriginalPhoto], readings: [String: BirdPhotoReading],
                             labels: [BirdSpeciesLabel], region: BirdRegion? = nil, works: [OutingWork] = [],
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
        for shots in OutingPlacer.bursts(photos) {
            var decided: [UUID?: [OriginalPhoto]] = [:], kept: [UUID?: OriginalDecision] = [:], burst: [OriginalPhoto] = []
            for photo in shots {
                let list = OriginalIdentity(photo).flatMap { decisions[$0] } ?? []
                if list.isEmpty { burst.append(photo); continue }
                decidedPhotos += 1
                for decision in list { decided[decision.taxonID, default: []].append(photo); kept[decision.taxonID] = decision }
            }
            for (taxonID, list) in decided {
                let decision = kept[taxonID]!, code = decision.ebirdCode, name = decision.taxon?.scientificName ?? ""
                let wanted = label(code: code, name: name)
                let best = list.compactMap { photo in readings[photo.id].flatMap { $0.resolve(labels: labels, region: region, outing: outing.union(wanted.map { [$0.ebirdCode] } ?? [])) }.map { (photo, $0) } }
                    .max { ($0.1.candidates.first?.score ?? 0) * (0.2 + $0.1.birdConfidence) < ($1.1.candidates.first?.score ?? 0) * (0.2 + $1.1.birdConfidence) }
                for photo in list where seen[photo.id] == nil { seen[photo.id] = readings[photo.id]?.resolve(labels: labels, region: region, outing: outing.union(wanted.map { [$0.ebirdCode] } ?? [])) }
                let group = OriginalGroup(photos: list, cover: best?.0 ?? list[list.count / 2], coverRegion: best?.1.region, candidates: [], decision: decision)
                guard let taxonID, let taxon = decision.taxon else { notBirds.append(group); continue }
                if let item = byTaxon[taxonID] {
                    if let index = listed.first(where: { $0.value.id == item.id })?.key { matched[index, default: []].append(group) } else { listOnlyDecided[item.id, default: []].append(group) }
                } else if let wanted { matched[wanted.index, default: []].append(group) }
                else { elsewhere[taxonID, default: (taxon, [])].1.append(group) }
            }
            guard !burst.isEmpty else { continue }
            let all = burst.compactMap { photo in readings[photo.id].flatMap { $0.resolve(labels: labels, region: region, outing: outing) }.map { (photo, $0) } }
            pending += burst.count - all.count
            for (photo, result) in all { seen[photo.id] = result }
            // Where a person has shown the bird, the searches that missed it have no say.
            let pointed = all.filter { readings[$0.0.id]?.isPointed == true }, read = pointed.isEmpty ? all : pointed
            guard !read.isEmpty else { undecided.append(OriginalGroup(photos: burst, cover: burst[burst.count / 2], coverRegion: nil, candidates: [], decision: nil)); continue }
            var totals: [Int: Double] = [:], clearest: [Int: BirdCandidate] = [:]
            for (_, result) in read {
                for candidate in result.candidates {
                    totals[candidate.id, default: 0] += candidate.weight * result.visibility
                    if candidate.score > clearest[candidate.id]?.score ?? -1 { clearest[candidate.id] = candidate }
                }
            }
            let ranked = totals.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }
            let top = ranked.first?.key
            let showing = read.filter { $0.1.candidates.first?.id == top }
            let best = showing.max { $0.1.candidates[0].score * (0.2 + $0.1.birdConfidence) < $1.1.candidates[0].score * (0.2 + $1.1.birdConfidence) }
            let cover = best ?? read[read.count / 2]
            let group = OriginalGroup(photos: burst, cover: cover.0, coverRegion: cover.1.region, candidates: ranked.prefix(5).compactMap { clearest[$0.key] }, decision: nil)
            let others = read.filter { if case .probablyNotBird = $0.1.presence { return true }; return false }.count
            if pointed.isEmpty, others * 2 >= read.count, !read.contains(where: { $0.1.presence == .likely }) { notBirds.append(group); continue }
            guard let top, let best else { undecided.append(group); continue }
            let recorded = listed[top] != nil, score = best.1.candidates[0].score
            let clear = ranked.count < 2 || ranked[0].value > ranked[1].value * 2
            let strong = recorded ? score >= 0.3 : score >= 0.8 && showing.contains { $0.1.presence == .likely }
            if clear, strong { matched[top, default: []].append(group) } else { undecided.append(group) }
        }
        // Every export of these originals, matched by the same rule that carries their species over.
        let worksBySecond = Dictionary(grouping: works) { String($0.capturedAt.prefix(19)) }
        func workIDs(of photos: [OriginalPhoto]) -> [UUID] {
            var seen = Set<UUID>()
            return photos.flatMap { photo in
                (photo.capturedAt.flatMap { worksBySecond[$0] } ?? []).filter { OriginalIdentity.isWork(named: $0.stem, fraction: $0.subsecond ?? "", of: photo.stem, fraction: photo.subsecond ?? "") }.map(\.photoID)
            }.filter { seen.insert($0).inserted }
        }
        func workIDs(_ groups: [OriginalGroup]) -> [UUID] { workIDs(of: groups.flatMap(\.photos)) }
        // What still needs a look comes first.
        func sorted(_ groups: [OriginalGroup]) -> [OriginalGroup] {
            groups.sorted { a, b in (a.decision == nil ? 1 : 0, a.suggestion?.score ?? 0, b.id) > (b.decision == nil ? 1 : 0, b.suggestion?.score ?? 0, a.id) }
        }
        let listedIDs = Dictionary(listed.map { ($0.value.id, $0.key) }, uniquingKeysWith: { a, _ in a })
        var rows = species.map { item -> OutingSpeciesRow in
            let index = listedIDs[item.id], groups = sorted((index.flatMap { matched[$0] } ?? []) + (listOnlyDecided[item.id] ?? []))
            return OutingSpeciesRow(id: "list:" + item.id, species: item, label: index.map { labels[$0] }, decidedTaxon: nil, groups: groups, workIDs: workIDs(groups))
        }
        rows += matched.filter { listed[$0.key] == nil }.map { index, groups in
            OutingSpeciesRow(id: "photo:" + labels[index].ebirdCode, species: nil, label: labels[index], decidedTaxon: groups.lazy.compactMap { $0.decision?.taxon }.first, groups: sorted(groups), workIDs: workIDs(groups))
        }
        rows += elsewhere.map { id, value in OutingSpeciesRow(id: "taxon:" + id.uuidString, species: nil, label: nil, decidedTaxon: value.0, groups: sorted(value.1), workIDs: workIDs(value.1)) }
        rows.sort { a, b in (a.photoCount, a.label?.scientificName ?? a.species?.scientificName ?? "") > (b.photoCount, b.label?.scientificName ?? b.species?.scientificName ?? "") }
        let allWorks = Set(workIDs(of: photos))
        return OutingReview(rows: rows, undecided: undecided, notBirds: notBirds, pending: pending, workIDs: allWorks, identifications: seen, decidedPhotoCount: decidedPhotos)
    }
}
