import Foundation

/// Each species' IUCN Red List category as AviList gives it, read from the table that comes with the app
/// (`avilist-iucn.json`, written by Scripts/generate_avilist_iucn.py). AviList, the consensus checklist eBird/Clements
/// follows, carries the category wherever BirdLife's species (the one the Red List assesses) is the same species, so
/// most of an atlas reads its statuses with no token and no network. Species the two lists draw differently have none
/// here; a person's IUCN token can fill those in (`IUCNStatusStore`).
public struct AviListStatuses: Sendable {
    /// "AviList v2026"
    public let version: String
    private let categories: [String: String]

    public static let empty = AviListStatuses(version: "", categories: [:])
    init(version: String, categories: [String: String]) { self.version = version; self.categories = categories }
    public init(data: Data) throws {
        struct Table: Decodable { let version: String; let categories: [String: String] }
        let table = try JSONDecoder().decode(Table.self, from: data)
        self.init(version: table.version, categories: table.categories)
    }

    public var count: Int { categories.count }

    /// The species' status under its own scientific name, or under one of the Red List's names for it
    /// (`IUCNStatusStore.listedNames`, then recorded as the name used); nil when AviList gives none.
    public func status(_ scientific: String) -> IUCNStatus? {
        guard let name = IUCNStatusStore.binomial(scientific) else { return nil }
        let key = name.genus + " " + name.species
        if let category = categories[key] { return status(category, listedName: nil) }
        for other in IUCNStatusStore.listedNames[key] ?? [] {
            if let category = categories[other] { return status(category, listedName: other) }
        }
        return nil
    }
    private func status(_ category: String, listedName: String?) -> IUCNStatus {
        IUCNStatus(category: category, trend: nil, yearPublished: nil, url: nil, fetchedAt: .distantPast, listedName: listedName, source: .aviList)
    }
}
