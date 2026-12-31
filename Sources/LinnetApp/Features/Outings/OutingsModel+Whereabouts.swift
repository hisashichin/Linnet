import Foundation
import LinnetCore

/// Photos that came in together: just added, or looked back at.
struct AddedPhotos: Equatable, Sendable {
    let personID: UUID
    var originalsRoot: String?
    /// Paths in the originals folder, and in the works folder.
    var originals: [String] = []
    var works: [String] = []
    /// Finished photos known by their record.
    var workIDs: [UUID] = []
    init(_ record: PhotoCopyRecord) { personID = record.personID; originalsRoot = record.originalsRoot; originals = record.originals; works = record.works }
    init(personID: UUID, workIDs: [UUID]) { self.personID = personID; self.workIDs = workIDs }
}

/// Where photos that came in went, for the page that says they are in and the one that looks back.
struct AddedWhereabouts: Equatable, Sendable {
    struct Stop: Equatable, Identifiable, Sendable {
        let outing: Outing
        var originals = 0
        var works = 0
        /// Finished photos that wait for a species.
        var unnamed = 0
        /// Five of them at most, from the first to the last, and one from the middle for its card.
        var pictures: [AddPicture] = []
        var cover: AddPicture?
        /// "11:46" of the first and the last.
        var start: String?
        var end: String?
        var count: Int { originals + works }
        /// There is something to identify at its desk.
        var waits: Bool { originals > 0 || unnamed > 0 }
        var id: OutingKey { outing.id }
    }
    /// The outings they went to, latest first.
    var stops: [Stop] = []
    /// Those that went to none: no outing that day, no shooting time, or more than one outing they could be of.
    var elsewhere = 0
    /// Finished photos that show no bird, as their originals do: they have no name and want none.
    var nonBirds = 0
    /// All that are still there, in the order taken.
    var pictures: [AddPicture] = []
    /// The outing each of them went to; those that went to none are not in it.
    var homes: [AddPicture: OutingKey] = [:]

    /// A RAW and its camera JPEG/HEIF are one photo, as everywhere. `outings` come newest first.
    static func of(_ photos: [(photo: OriginalPhoto, outing: OutingKey?)], works: [(work: OutingWork, outing: OutingKey?)], in outings: [Outing], root: URL?) -> AddedWhereabouts {
        struct Shot { let time: String; let name: String; let picture: AddPicture; let outing: OutingKey?; let isWork: Bool; var isNamed = true; var isNonBird = false }
        var shots = root.map { root in photos.map { Shot(time: $0.photo.capturedAt ?? "", name: $0.photo.path, picture: .file(root.appendingPathComponent($0.photo.path)), outing: $0.outing, isWork: false) } } ?? []
        shots += works.map { Shot(time: $0.work.capturedAt ?? "", name: $0.work.stem, picture: .work($0.work.photoID), outing: $0.outing, isWork: true, isNamed: $0.work.isNamed, isNonBird: $0.work.isNonBird) }
        shots.sort { ($0.time, $0.name) < ($1.time, $1.name) }
        func clock(_ shot: Shot?) -> String? { shot.flatMap { $0.time.count >= 16 ? String($0.time.dropFirst(11).prefix(5)) : nil } }
        let placed = Dictionary(grouping: shots.filter { $0.outing != nil }) { $0.outing! }
        var homes: [AddPicture: OutingKey] = [:]
        for shot in shots { if let outing = shot.outing { homes[shot.picture] = outing } }
        return AddedWhereabouts(stops: outings.compactMap { outing in
            guard let mine = placed[outing.id] else { return nil }
            let finished = mine.filter(\.isWork).count, own = mine.count == finished ? mine : mine.filter { !$0.isWork }
            // From the middle: the first few are of the way there, as often as not.
            return Stop(outing: outing, originals: mine.count - finished, works: finished, unnamed: mine.filter { !$0.isNamed }.count, pictures: AddMosaic.picks(mine.map(\.picture)), cover: own[own.count / 2].picture, start: clock(mine.first), end: clock(mine.last))
        }, elsewhere: shots.filter { $0.outing == nil && !$0.isNonBird }.count, nonBirds: shots.filter(\.isNonBird).count, pictures: shots.map(\.picture), homes: homes)
    }
}

extension OutingsModel {
    /// Sorts these photos into the member's outings. `fresh`: they came in just now, so their folder is looked through again
    /// (files already known are not opened again).
    func whereabouts(of added: AddedPhotos, in app: AppModel, fresh: Bool = false) async -> AddedWhereabouts? {
        let person = added.personID
        guard let library = try? await app.workspace.library(), let outings = try? await library.outings(personID: person) else { return nil }
        let root = added.originalsRoot.map { URL(fileURLWithPath: $0, isDirectory: true) }, sorter = await sorter(outings, person: person, app: app)
        var all: [OriginalPhoto] = []
        if let root {
            let cache = OriginalsCache.shared(root: root)
            if fresh, !added.originals.isEmpty { all = (try? await cache.rescan()) ?? [] } else { all = await cache.photos() }
        }
        var works: [OutingWork] = [], links: [UUID: Set<OutingKey>] = [:]
        if !added.works.isEmpty || !added.workIDs.isEmpty {
            let ids = added.works.isEmpty ? Set(added.workIDs) : ((try? await library.workIDs(personID: person, paths: added.works)) ?? []).union(added.workIDs)
            works = ((try? await library.outingWorks(personID: person)) ?? []).filter { ids.contains($0.photoID) }
            links = (try? await library.photoOutingLinks()) ?? [:]
        }
        guard !Task.isCancelled else { return nil }
        let wanted = Set(added.originals), photos = all, finished = works, known = links
        return await Task.detached(priority: .userInitiated) {
            func home(_ placement: OriginalPlacement) -> OutingKey? { if case .placed(let key) = placement { key } else { nil } }
            let mine = photos.filter { wanted.contains($0.path) }.map { (photo: $0, outing: home(sorter.sort($0).placement)) }
            var done: [(work: OutingWork, outing: OutingKey?)] = []
            if !finished.isEmpty {
                // A finished photo goes with its original, wherever that is.
                let sorted = WorksSorter(outings: outings, links: known).sort(finished, originals: photos.map { ($0, home(sorter.sort($0).placement)) })
                let homes = Dictionary(sorted.placed.flatMap { key, works in works.map { ($0.photoID, key) } }, uniquingKeysWith: { a, _ in a })
                done = finished.map { ($0, homes[$0.photoID]) }
            }
            return AddedWhereabouts.of(mine, works: done, in: outings, root: root)
        }.value
    }
}
