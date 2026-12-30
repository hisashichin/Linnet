import Foundation

/// A species as the Red List is asked about it: by eBird's code, which stays when a bird is renamed, and by its name.
public struct IUCNSpecies: Hashable, Sendable {
    public let scientific: String, code: String?
    public init(_ scientific: String, code: String? = nil) { self.scientific = scientific; self.code = code }
}

/// The birds of the IUCN Red List by eBird's species, read from the table that comes with the app (`red-list-birds.json`, written by
/// Scripts/generate_red_list.py from the Red List itself). Every species eBird has is in it: assessed, counted under another by the
/// Red List, or not assessed; and every bird of the Red List is found under the Red List's own name. So what the app says of a bird
/// does not hang on the two lists having named it alike.
public struct RedListBirds: Sendable {
    public enum Answer: Equatable, Sendable {
        /// Its own assessment.
        case own(IUCNStatus)
        /// The assessment of the species the Red List counts it under.
        case within(IUCNStatus)
        /// eBird's species, which the Red List does not assess by itself.
        case notAssessed
        /// Not in the table: a bird eBird took in later, or not a bird.
        case unknown
    }
    /// "2026-1", and the day that version was published, "2026-07-28".
    public let version, published: String
    private let table: RedListTable?
    private struct Row: Sendable { let category, page: String, listed: String?, within: Bool }
    /// By eBird's code; nil for a species that is not assessed.
    private let byCode: [String: Row?]
    private let codes: [String: String]
    /// The Red List's birds that eBird does not separate, by name.
    private let others: [String: Row]

    public static let empty = RedListBirds(nil)
    public init(data: Data) throws { self.init(try JSONDecoder().decode(RedListTable.self, from: data)) }
    /// This table with what the Red List's archive says now, and as it is to be kept.
    public func updated(from zip: Data) throws -> (birds: RedListBirds, data: Data) {
        guard let table else { throw TaxonomySyncError.invalidResponse(L("无法读取随 App 提供的资料")) }
        let new = table.updated(with: try RedListArchive(zip: zip)), encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (RedListBirds(new), try encoder.encode(new))
    }
    init(_ table: RedListTable?) {
        self.table = table; version = table?.version ?? ""; published = table?.published ?? ""
        guard let table else { byCode = [:]; codes = [:]; others = [:]; return }
        var byCode: [String: Row?] = [:], codes = table.also, others: [String: Row] = [:]
        for row in table.own where row.count >= 4 { byCode[row[0]] = .some(Row(category: row[2], page: row[3], listed: row.count > 4 ? row[4] : nil, within: false)); codes[row[1]] = row[0] }
        for row in table.within where row.count >= 5 { byCode[row[0]] = .some(Row(category: row[2], page: row[3], listed: row[4], within: true)); codes[row[1]] = row[0] }
        for row in table.none where row.count >= 2 { byCode[row[0]] = .some(nil); codes[row[1]] = row[0] }
        for row in table.others where row.count >= 3 { others[row[0]] = Row(category: row[1], page: row[2], listed: nil, within: false) }
        self.byCode = byCode; self.codes = codes; self.others = others
    }

    /// How many species of eBird's it knows.
    public var count: Int { byCode.count }

    public func answer(_ species: IUCNSpecies) -> Answer {
        let name = Self.binomial(species.scientific)
        // The Red List's own name for a bird eBird has put under another one says more than the code of that other.
        if let name, codes[name] == nil, let row = others[name] { return .own(status(row)) }
        guard let code = species.code.flatMap({ byCode[$0] == nil ? nil : $0 }) ?? name.flatMap({ codes[$0] }), let known = byCode[code] else { return .unknown }
        guard let row = known else { return .notAssessed }
        return row.within ? .within(status(row)) : .own(status(row))
    }
    private func status(_ row: Row) -> IUCNStatus {
        IUCNStatus(category: row.category, url: URL(string: "https://www.iucnredlist.org/species/" + row.page), listedName: row.listed, isWithin: row.within)
    }
    /// "ardea  ALBA" → "Ardea alba"; nil for anything but a plain binomial.
    static func binomial(_ scientific: String) -> String? {
        let words = scientific.split(whereSeparator: \.isWhitespace)
        guard words.count == 2, words.allSatisfy({ (2...40).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isLetter || $0 == "-" } }) else { return nil }
        return words[0].prefix(1).uppercased() + words[0].dropFirst().lowercased() + " " + words[1].lowercased()
    }
}
