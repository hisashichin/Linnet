import Foundation
import NatureAtlasCore

/// Where photos just copied into an originals folder went, for the page that says the copy is done.
struct OriginalsWhereabouts: Equatable {
    struct Stop: Equatable, Identifiable {
        let outing: Outing
        let count: Int
        var id: OutingKey { outing.id }
    }
    /// The outings they went to, latest first.
    var stops: [Stop] = []
    /// Those that went to none: no outing that day, no shooting time, or more than one outing they could be of.
    var elsewhere = 0

    /// A RAW and its camera JPEG/HEIF are one photo, as everywhere.
    static func of(_ photos: [OriginalPhoto], in outings: [Outing], by sorter: OriginalsSorter) -> OriginalsWhereabouts {
        var counts: [OutingKey: Int] = [:], elsewhere = 0
        for photo in photos { if case .placed(let key) = sorter.sort(photo).placement { counts[key, default: 0] += 1 } else { elsewhere += 1 } }
        // `outings` come newest first.
        return OriginalsWhereabouts(stops: outings.compactMap { outing in counts[outing.id].map { Stop(outing: outing, count: $0) } }, elsewhere: elsewhere)
    }
}

extension OutingsModel {
    /// Reads the folder (files already known are not opened again) and sorts these of its photos into the member's outings.
    func whereabouts(of paths: [String], in root: URL, person: UUID) async -> OriginalsWhereabouts? {
        guard let app, let photos = try? await OriginalsCache.shared(root: root).rescan(),
              let outings = try? await app.workspace.library().outings(personID: person), !Task.isCancelled else { return nil }
        let wanted = Set(paths)
        return .of(photos.filter { wanted.contains($0.path) }, in: outings, by: await sorter(outings, person: person, app: app))
    }
}
