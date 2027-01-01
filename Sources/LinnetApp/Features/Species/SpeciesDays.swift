import Foundation
import LinnetCore

/// One time a species was met: an outing of the member's that lists it, or a day it was photographed without being on a list.
struct SpeciesVisit: Equatable, Sendable, Identifiable {
    enum Count: Equatable, Sendable { case exact(Int64), uncounted, unlisted, none }
    /// The outing it was on; nil for a photo that belongs to none.
    let outing: OutingKey?
    let date: String
    let time: String?
    /// The place in eBird's words, with its region for setting it in the right language.
    let place: String?
    let latitude: Double?
    let longitude: Double?
    let region: String?
    var count: Count
    /// How many checklists of the outing list it.
    var lists = 1
    /// The name a cover of this species has among those chosen for the outing (`OutingsModel.coverSlot`).
    var slot: String?
    var id: String { outing.map { "\($0.date)|\($0.place)|\($0.checklist)" } ?? "day|" + date }
    var isListed: Bool { count != .unlisted }
    var sun: Double {
        guard let time, let latitude, let longitude else { return SkyLight.unknown }
        return SunHeight.degrees(date: date, time: time, latitude: latitude, longitude: longitude, region: region) ?? SkyLight.unknown
    }
    init(outing: OutingKey?, date: String, time: String?, place: String?, latitude: Double?, longitude: Double?, region: String?, count: Count, lists: Int = 1, slot: String? = nil) {
        self.outing = outing; self.date = date; self.time = time; self.place = place; self.latitude = latitude; self.longitude = longitude
        self.region = region; self.count = count; self.lists = lists; self.slot = slot
    }
    /// The outing itself, `species` as it is on it (nil: photographed there, but not on its list).
    init(_ outing: Outing, species: OutingSpecies?) {
        let count: Count = if let species { species.count.map { .exact($0) } ?? (species.hasUncounted ? .uncounted : outing.checklists.isEmpty ? .none : .uncounted) } else { outing.checklists.isEmpty ? .none : .unlisted }
        self.init(outing: outing.id, date: outing.date, time: outing.startTime.map { String($0.prefix(5)) }, place: outing.placeName, latitude: outing.latitude, longitude: outing.longitude,
                  region: outing.regionCode, count: count, lists: max(1, species?.listedOn.count ?? 1), slot: species.map { $0.ebirdCode ?? $0.scientificName })
    }
    /// Of these visits, earliest first, the one of that day under way when a photo was taken, else the first of the day.
    static func underWay(_ taken: String, of visits: [SpeciesVisit]) -> SpeciesVisit? {
        let date = taken.prefix(10), time = taken.dropFirst(11).prefix(5), those = visits.filter { $0.date == date }
        return those.last { ($0.time ?? "") <= time } ?? those.first
    }
    static func before(_ a: SpeciesVisit, _ b: SpeciesVisit) -> Bool { (a.date, a.time ?? "99", a.id) < (b.date, b.time ?? "99", b.id) }
}

/// A visit with the photos taken of the species then.
struct SpeciesDay: Equatable, Identifiable {
    let visit: SpeciesVisit
    /// How high the sun stood: worked out once, for the page asks with every frame on the way from day to day.
    let sun: Double
    init(visit: SpeciesVisit) { self.visit = visit; sun = visit.sun }
    /// Finished photos in the order they were taken.
    var works: [Photo] = []
    /// Originals confirmed as the species, each once.
    var originals: [ConfirmedOriginal] = []
    /// What stands for the day; nil under an open sky.
    var cover: LifeDexBrowserModel.Picture?
    var id: String { visit.id }
    static func == (a: SpeciesDay, b: SpeciesDay) -> Bool {
        a.visit == b.visit && a.cover == b.cover && a.originals == b.originals && a.works.map(\.id) == b.works.map(\.id) && a.works.map(\.metadata.revision) == b.works.map(\.metadata.revision)
    }

    /// Whether this picture of the species was taken then.
    func holds(_ picture: LifeDexBrowserModel.Picture) -> Bool {
        switch picture { case .work(let id, _): works.contains { $0.id == id }; case .original(let cover): originals.contains { $0.originalID == cover.originalID } }
    }
    static func taken(_ photo: Photo) -> String? { photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal }

    /// The visits with their photos, earliest first. A photo belongs to the visit of its day that had begun when it was taken; on a day the
    /// species is on no list, `outings` says where the member was.
    static func made(visits: [SpeciesVisit], works: [Photo], originals: [ConfirmedOriginal], outings: [String: [SpeciesVisit]]) -> [SpeciesDay] {
        var days = visits.map { SpeciesDay(visit: $0) }
        var index = Dictionary(grouping: days.indices, by: { days[$0].visit.date })
        func place(_ taken: String) -> Int? {
            let date = String(taken.prefix(10)), time = String(taken.dropFirst(11).prefix(5))
            guard date.count == 10 else { return nil }
            if index[date] == nil {
                // The outing of that day under way then, else its nearest, as a day of its own.
                let there = outings[date].flatMap { list in list.last { ($0.time ?? "") <= time } ?? list.first }
                days.append(SpeciesDay(visit: there ?? SpeciesVisit(outing: nil, date: date, time: time.isEmpty ? nil : time, place: nil, latitude: nil, longitude: nil, region: nil, count: .none)))
                index[date] = [days.count - 1]
            }
            let those = index[date] ?? []
            return those.last { (days[$0].visit.time ?? "") <= time } ?? those.first
        }
        for photo in works { if let taken = taken(photo), let at = place(taken) { days[at].works.append(photo) } }
        var known = Set<String>()
        for original in originals.sorted(by: { $0.capturedAt < $1.capturedAt }) where known.insert(OriginalNoteKey(path: original.path, capturedAt: original.capturedAt, fileSize: 0).text).inserted {
            if let at = place(original.capturedAt) { days[at].originals.append(original) }
        }
        for i in days.indices { days[i].works.sort { (taken($0) ?? "", $0.id.uuidString) < (taken($1) ?? "", $1.id.uuidString) } }
        return days.sorted { SpeciesVisit.before($0.visit, $1.visit) }
    }

    /// The finished photo that stands for a day: 精选, then the stars, then the original's own mark, then the first taken.
    static func best(_ works: [Photo], score: (Photo) -> Double?) -> Photo? {
        works.min { a, b in
            func rank(_ p: Photo) -> [Double] { [p.fields.isFeatured ? 0 : 1, -Double(p.fields.rating ?? 0), -(score(p) ?? -1)] }
            let x = rank(a), y = rank(b)
            return x != y ? x.lexicographicallyPrecedes(y) : (taken(a) ?? "", a.id.uuidString) < (taken(b) ?? "", b.id.uuidString)
        }
    }

    /// Where the page opens: on the day of the photo that was clicked, else of the card's picture, else the last sighting.
    static func start(_ days: [SpeciesDay], photo: UUID?, card: LifeDexBrowserModel.Picture?) -> Int {
        if let photo, let at = days.firstIndex(where: { $0.works.contains { $0.id == photo } }) { return at }
        switch card {
        case .work(let id, _): if let at = days.firstIndex(where: { $0.works.contains { $0.id == id } }) { return at }
        case .original(let cover): if let at = days.firstIndex(where: { $0.originals.contains { $0.originalID == cover.originalID } }) { return at }
        case nil: break
        }
        return days.lastIndex { $0.visit.isListed } ?? max(0, days.count - 1)
    }
}
