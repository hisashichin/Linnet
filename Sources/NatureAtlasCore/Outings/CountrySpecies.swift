import Foundation

/// Which birds are recorded in which country: the list that comes with the app (`region-species.json`, written by
/// Scripts/generate_region_species.py from the eBird Observation Dataset on GBIF, CC BY 4.0), for whoever has given no eBird API
/// key. Without any list the bird model offered species of other continents: with a checklist one photo in twenty, without one in six.
/// A key brings eBird's own lists, by province, in its place.
public struct CountrySpecies: Sendable {
    private struct File: Decodable { let species: String; let countries: [String: String]; let published: String }
    private let codes: [String]
    private let countries: [String: String]
    /// The day the records were published.
    public let published: String

    public init(data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        codes = file.species.split(separator: " ").map(String.init); countries = file.countries; published = file.published
    }

    /// How likely a species is that the list does not have. Not none: eBird withholds the records of birds that are persecuted
    /// (in Japan 48 species, the golden eagle and Blakiston's fish owl among them), so it stays among the candidates, behind
    /// nearly any bird of the country. Tried on 2,569 photos of three outings: without a checklist, birds that do not live in
    /// Japan came first in 18 instead of 309.
    public static let elsewhereWeight = 0.01

    /// For a country or a province in it ("JP", "JP-13"). A species with only a few records in the country counts as known
    /// elsewhere in it: possible, but it needs a much clearer picture.
    public func region(_ text: String) -> BirdRegion? {
        guard let code = EBirdRegionStore.normalized(text).map({ String($0.prefix(2)) }), let packed = countries[code] else { return nil }
        let parts = packed.split(separator: "|", omittingEmptySubsequences: false).map(species)
        return BirdRegion(code: code, local: parts[0], national: parts.count > 1 ? parts[1] : [], elsewhere: Self.elsewhereWeight)
    }
    /// Steps from one species' number to the next, in base 36.
    private func species(_ packed: Substring) -> Set<String> {
        var number = 0, result = Set<String>()
        for word in packed.split(separator: " ") {
            guard let step = Int(word, radix: 36) else { continue }
            number += step
            if codes.indices.contains(number) { result.insert(codes[number]) }
        }
        return result
    }
}
