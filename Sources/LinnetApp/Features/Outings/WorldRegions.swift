import Foundation

/// A country of Natural Earth's 1:50m admin-0 set (public domain), as bundled in world-regions.json.
struct WorldRegion: Decodable, Identifiable {
    var id: String { code }
    let code: String
    let name: String
    let polygons: [[[[Double]]]]
}

@MainActor enum WorldRegions {
    static let all: [WorldRegion] = {
        guard let url = Bundle.main.url(forResource: "world-regions", withExtension: "json"),
              let data = try? Data(contentsOf: url), let regions = try? JSONDecoder().decode([WorldRegion].self, from: data) else { return [] }
        return regions
    }()
}
