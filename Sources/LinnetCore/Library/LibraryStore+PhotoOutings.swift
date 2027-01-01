import Foundation
import Synchronization

/// An outing made from photos of a day without a checklist: when and where they were taken. Its species are the ones
/// decided on its photos. Kept in `library_metadata`, one row each.
public struct PhotoMadeOuting: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let personID: UUID
    /// yyyy-MM-dd
    public let date: String
    /// "06:58" of its first and last photo.
    public let start: String
    public let end: String
    /// Empty until the person names it, when no known place is near.
    public var name: String
    public let latitude: Double?
    public let longitude: Double?
    /// The known place it is at (`OutingKey.place`), nil for a place of its own.
    public let place: String?
    /// eBird's code of the province it is in, read off the map from the photos' position ("JP-12").
    public let region: String?
    /// As the map names it, in the language the app was in. Missing in older ones.
    public let city: String?
    /// The position is that of the place chosen, as the photos have none.
    public let isPinned: Bool?
    public init(id: UUID = UUID(), personID: UUID, date: String, start: String, end: String, name: String, latitude: Double?, longitude: Double?, place: String?, region: String? = nil, city: String? = nil, isPinned: Bool? = nil) {
        self.id = id; self.personID = personID; self.date = date; self.start = start; self.end = end; self.name = name; self.latitude = latitude; self.longitude = longitude; self.place = place; self.region = region; self.city = city; self.isPinned = isPinned
    }
    /// The same outing at this place. Photos that know their position keep it: a park's own may lie kilometres from where they were
    /// taken. At a known place it is that one's, as it always was.
    public func at(_ new: PhotoPlace) -> PhotoMadeOuting {
        let isOwn = latitude != nil && isPinned != true && new.place == nil
        return PhotoMadeOuting(id: id, personID: personID, date: date, start: start, end: end, name: new.name, latitude: isOwn ? latitude : new.latitude, longitude: isOwn ? longitude : new.longitude,
                               place: new.place, region: new.region ?? region, city: new.city, isPinned: isOwn || new.latitude == nil || latitude != nil && isPinned != true ? nil : true)
    }
    public var chosen: PhotoPlace { PhotoPlace(name: name, latitude: latitude, longitude: longitude, region: region, city: city, place: place) }
    var minutes: ClosedRange<Int>? {
        guard let a = Outing.minutes(start), let b = Outing.minutes(end) else { return nil }
        return min(a, b)...max(a, b)
    }

    /// Whether a checklist of that day is of the same outing: at the same place, or written while the photos were taken. The
    /// checklist then stands for it, with the photos and their species.
    func isCovered(by outing: Outing) -> Bool {
        guard outing.id.personID == personID, outing.date == date, outing.fromPhotos == nil else { return false }
        let margin = OutingPlacer.marginMinutes
        if let minutes, outing.timeWindows.contains(where: { ($0.lowerBound - margin...$0.upperBound + margin).overlaps(minutes) }) { return true }
        guard let latitude, let longitude, let a = outing.latitude, let b = outing.longitude else { return place == nil ? outing.timeWindows.isEmpty : outing.id.place == place }
        return Outing.kilometers((latitude, longitude), (a, b)) <= OutingPlacer.nearKilometers
    }
}

/// What an outing made from photos is called while it has no name: the province and city it was in, which the app knows the names of.
public enum UnnamedPlaces {
    private static let words = Mutex<(@Sendable (String?, String?) -> String?)?>(nil)
    public static func use(_ name: @escaping @Sendable (_ region: String?, _ city: String?) -> String?) { words.withLock { $0 = name } }
    static func name(_ region: String?, _ city: String?) -> String? { words.withLock { $0 }?(region, city) }
}

extension LibraryStore {
    private static let photoOutingPrefix = "outing.photos.v1."

    func photoOutings(database db: SQLiteConnection) throws -> [PhotoMadeOuting] {
        try db.query("SELECT value FROM library_metadata WHERE key>=? AND key<? ORDER BY key", [.text(Self.photoOutingPrefix), .text("outing.photos.v1/")])
            .compactMap { try? JSONDecoder().decode(PhotoMadeOuting.self, from: Data($0.string("value").utf8)) }
    }
    /// Keeps an outing made from photos (again, under another name).
    public func savePhotoOutings(_ outings: [PhotoMadeOuting]) throws {
        let db = try connection()
        try db.transaction {
            for outing in outings {
                guard UnplacedPhotos.day(outing.date) != nil, outing.minutes != nil else { throw AtlasDataError.invalidField("photoOuting") }
                try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(Self.photoOutingPrefix + outing.id.uuidString), .text(try ImportCanonical.json(outing))])
            }
        }
    }
    /// Its photos go back among those of no outing; the species decided on them stay decided.
    public func removePhotoOutings(_ ids: [UUID]) throws {
        let db = try connection()
        try db.transaction { for id in ids { try db.execute("DELETE FROM library_metadata WHERE key=?", [.text(Self.photoOutingPrefix + id.uuidString)]) } }
    }

    /// The outings made from photos that no checklist stands for, beside the member's others of `all`. Nothing is stored about
    /// a checklist taking one's place: withdrawn, the outing from photos is there again.
    func photoOutings(beside all: [Outing], people: [UUID: Person], codes: [UUID: String], taxa: [UUID: TaxonFields], sequence: (String?, String) -> Double, database db: SQLiteConnection) throws -> [Outing] {
        let made = try photoOutings(database: db)
        guard !made.isEmpty else { return [] }
        let byDay = Dictionary(grouping: all) { $0.id.personID.uuidString + $0.date }
        let kept = made.filter { item in people[item.personID] != nil && !(byDay[item.personID.uuidString + item.date] ?? []).contains(where: item.isCovered) }
        let regions = Dictionary(all.compactMap { outing in outing.regionCode.map { (outing.id.place, $0) } }, uniquingKeysWith: { a, _ in a })
        var taken = Set(all.map(\.id)), keys: [UUID: OutingKey] = [:]
        for item in kept {
            var key = OutingKey(personID: item.personID, date: item.date, place: item.place ?? "photos:" + item.id.uuidString)
            if taken.contains(key) { key = OutingKey(personID: item.personID, date: item.date, place: "photos:" + item.id.uuidString) }
            taken.insert(key); keys[item.id] = key
        }
        // The species: those decided on its originals, and those its finished photos were named as.
        let own = Dictionary(keys.map { ($1, $0) }, uniquingKeysWith: { a, _ in a }), index = OutingIndex(all), said = try workPlaces(database: db).mapValues { index[$0] ?? $0 }
        var species: [UUID: [UUID: TaxonFields]] = [:], named: [String: [(minute: String, taxon: UUID)]] = [:]
        for row in try kept.isEmpty ? [] : db.query("""
            SELECT p.id,p.photographer_person_id,COALESCE(p.corrected_capture_local,p.capture_local) AS at,pt.taxon_id FROM photo_taxa pt JOIN photos p ON p.id=pt.photo_id
            WHERE pt.deleted_at IS NULL AND p.deleted_at IS NULL AND p.media_role='personal' AND p.file_state='ready' AND p.photographer_person_id IS NOT NULL
            """) {
            let taxonID = try row.uuid("taxon_id")
            if let outing = said[try row.uuid("id")], taken.contains(outing) { if let item = own[outing], let taxon = taxa[taxonID] { species[item, default: [:]][taxonID] = taxon }; continue }
            guard let at = try row.optionalString("at"), at.count >= 16 else { continue }
            named[try row.string("photographer_person_id") + at.prefix(10), default: []].append((String(at.dropFirst(11).prefix(5)), taxonID))
        }
        for items in Dictionary(grouping: kept, by: { $0.personID.uuidString + "|" + $0.date }).values {
            let person = items[0].personID, date = items[0].date, lists = byDay[person.uuidString + date] ?? []
            let decided = try db.query("""
                SELECT DISTINCT o.captured_local,i.taxon_id FROM original_identifications i JOIN originals o ON o.id=i.original_id AND o.deleted_at IS NULL
                WHERE i.deleted_at IS NULL AND i.taxon_id IS NOT NULL AND o.person_id=? AND o.captured_local LIKE ?
                """, [.text(person.uuidString), .text(date + "%")]).map { (minute: String(try $0.string("captured_local").dropFirst(11).prefix(5)), taxon: try $0.uuid("taxon_id")) }
            for (time, taxonID) in decided + (named[person.uuidString + date] ?? []) {
                guard let minute = Outing.minutes(time), let taxon = taxa[taxonID] else { continue }
                func gap(_ window: ClosedRange<Int>) -> Int { minute < window.lowerBound ? window.lowerBound - minute : max(0, minute - window.upperBound) }
                // Of the outing nearest in time, which may be one with a checklist somewhere else that day.
                guard let nearest = items.compactMap({ item in item.minutes.map { (item.id, gap($0)) } }).min(by: { $0.1 < $1.1 }),
                      nearest.1 <= lists.flatMap(\.timeWindows).map(gap).min() ?? .max else { continue }
                species[nearest.0, default: [:]][taxonID] = taxon
            }
        }
        return kept.compactMap { item in
            guard let person = people[item.personID], let key = keys[item.id] else { return nil }
            let list = (species[item.id] ?? [:]).map { id, taxon in
                OutingSpecies(id: id.uuidString, taxonID: id, taxon: taxon, originalName: taxon.englishName ?? taxon.scientificName, scientificName: taxon.scientificName, ebirdCode: codes[id], count: nil, hasUncounted: false)
            }.map { ($0, sequence($0.ebirdCode, $0.scientificName)) }.sorted { ($0.1, $0.0.scientificName) < ($1.1, $1.0.scientificName) }.map(\.0)
            return Outing(id: key, person: person, placeName: item.name.isEmpty ? UnnamedPlaces.name(item.region, item.city) ?? L("未命名地点") : item.name, latitude: item.latitude, longitude: item.longitude,
                          regionCode: item.place.flatMap { regions[$0] } ?? item.region, checklists: [], species: list, fromPhotos: item)
        }
    }
}
