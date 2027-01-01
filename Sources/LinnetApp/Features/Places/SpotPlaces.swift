import LinnetCore

/// What the places of photos about to be added are called: as somebody chose, else as it is known already.
struct SpotPlaces: Equatable {
    /// By `PhotoSpot.id`.
    private(set) var chosen: [String: PhotoPlace] = [:]
    /// Where all photos without a position were taken, asked once for the lot.
    var region: String?

    /// The place as far as it is known; a name is missing where nobody chose, nobody was there before and the folder says nothing.
    /// `mapped`: the province its position is in.
    func place(of spot: PhotoSpot, known: [PhotoPlace], mapped: String?, city: String? = nil) -> PhotoPlace {
        if var place = chosen[spot.id] { if place.region == nil { place.region = mapped ?? region }; return place }
        if let near = Self.nearest(known, to: spot) { return near }
        // A folder is named by the person, and a place of that name may be known.
        if spot.position == nil, let folder = spot.folder, let same = known.first(where: { $0.name == folder }) { return same }
        return PhotoPlace(name: spot.folder ?? "", region: mapped ?? (spot.position == nil ? region : nil), city: city)
    }
    /// The nearest known place within the five kilometres that count as one.
    static func nearest(_ known: [PhotoPlace], to spot: PhotoSpot) -> PhotoPlace? {
        guard let here = spot.position else { return nil }
        return known.compactMap { place in place.latitude.flatMap { a in place.longitude.map { (place, Outing.kilometers(here, (a, $0))) } } }.filter { $0.1 <= 5 }.min { $0.1 < $1.1 }?.0
    }
    /// The others that are of the same place, and so take its name too.
    static func alike(_ spot: PhotoSpot, among spots: [PhotoSpot]) -> [PhotoSpot] { spots.filter { $0.id != spot.id && $0.isSame(as: spot) } }
    mutating func choose(_ place: PhotoPlace, for spot: PhotoSpot, among spots: [PhotoSpot]) { for one in [spot] + Self.alike(spot, among: spots) { chosen[one.id] = place } }
    /// What came to be known of a place already chosen, unless another was chosen meanwhile.
    mutating func refine(_ place: PhotoPlace, to better: PhotoPlace) { for (id, one) in chosen where one == place { chosen[id] = better } }
}

extension PhotoPlace {
    /// A member's places, the latest first, each name once.
    static func known(from outings: [Outing]) -> [PhotoPlace] {
        var seen = Set<String>()
        return outings.compactMap { outing in
            guard outing.fromPhotos?.name.isEmpty != true, seen.insert(outing.placeName).inserted else { return nil }
            return PhotoPlace(name: outing.placeName, latitude: outing.latitude, longitude: outing.longitude, region: outing.regionCode, city: outing.fromPhotos?.city, place: outing.id.place)
        }
    }
}
