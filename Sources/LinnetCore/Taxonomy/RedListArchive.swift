import Foundation

/// The Red List as IUCN gives it out through GBIF (CC BY 4.0): one zip of 21 MB with every species, of which only the birds are read.
/// The app comes with a table made from it (`RedListBirds`); when a later one is out the person can have the table brought up to date.
public struct RedListArchive: Sendable {
    struct Bird: Sendable { let name, category, page: String }
    /// "2026-1", and the day it was published, "2026-07-28".
    let version, published: String
    /// By the Red List's own number for the bird, which stays whatever it is called.
    let birds: [Int: Bird]
    /// The numbers of the birds a name is a synonym of.
    let synonyms: [String: Set<Int>]

    public static let about = URL(string: "https://api.gbif.org/v1/dataset/19491596-35ae-4a91-9a98-85cf505f1bd3")!
    public static let download = URL(string: "https://hosted-datasets.gbif.org/datasets/iucn/iucn-latest.zip")!

    /// The day the latest one was published, by GBIF's few lines about it.
    public static func latest(client: TaxonomyHTTPClient) async throws -> String { try published(in: await client.json(at: about)) }
    static func published(in data: Data) throws -> String {
        guard let about = try JSONSerialization.jsonObject(with: data) as? [String: Any], let stamp = about["pubDate"] as? String, isDay(String(stamp.prefix(10))) else { throw invalid }
        return String(stamp.prefix(10))
    }
    static func isDay(_ text: String) -> Bool { text.range(of: #"^20\d\d-[01]\d-[0-3]\d$"#, options: .regularExpression) != nil }
    private static var invalid: TaxonomySyncError { .invalidResponse(L("红色名录的资料无法识别")) }
    private static let categories = ["Least Concern": "LC", "Near Threatened": "NT", "Vulnerable": "VU", "Endangered": "EN", "Critically Endangered": "CR",
                                     "Extinct in the Wild": "EW", "Extinct": "EX", "Data Deficient": "DD"]

    init(version: String, published: String, birds: [Int: Bird], synonyms: [String: Set<Int>]) { self.version = version; self.published = published; self.birds = birds; self.synonyms = synonyms }

    /// `least`: with fewer birds than this it is not the Red List, or not all of it.
    init(zip: Data, least: Int = 10_000) throws {
        let files = try ZipArchive.files(["eml.xml", "taxon.txt", "distribution.txt"], in: zip, limit: 400_000_000)
        guard let eml = files["eml.xml"], let taxa = files["taxon.txt"], let places = files["distribution.txt"] else { throw Self.invalid }
        let text = String(decoding: eml, as: UTF8.self)
        func first(_ pattern: String) -> String? { text.range(of: pattern, options: .regularExpression).map { String(text[$0]) } }
        guard let version = first(#"Version 20\d\d-\d+(?!\d*-)"#)?.dropFirst("Version ".count), let day = first(#"<pubDate>\s*20\d\d-[01]\d-[0-3]\d"#)?.suffix(10) else { throw Self.invalid }
        // The rows of every plant and animal go by; only those of the birds are made into text.
        var named: [Int: (name: String, page: String)] = [:], synonyms: [String: Set<Int>] = [:], categories: [Int: String] = [:]
        Self.rows(taxa, columns: 16) { row in
            guard row.is(4, "AVES"), row.is(12, "accepted"), row.is(10, "species"), let id = row.number(0) else { return }
            let page = row.text(15).split(whereSeparator: { !$0.isNumber }).suffix(2).joined(separator: "/")
            named[id] = (row.text(7) + " " + row.text(8), page)
        }
        Self.rows(taxa, columns: 14) { row in
            guard row.is(12, "synonym"), let id = row.number(13), named[id] != nil else { return }
            // The whole name, its author after it; a subspecies' (a third small word) says nothing of the species.
            let words = row.text(1).split(separator: " ").prefix(3)
            guard words.count > 1, !(words.count > 2 && words[2].count > 2 && words[2].allSatisfy { $0.isASCII && $0.isLowercase || $0 == "-" }) else { return }
            synonyms[words[0] + " " + words[1], default: []].insert(id)
        }
        Self.rows(places, columns: 6) { row in
            guard row.is(2, "Global"), let id = row.number(0), named[id] != nil else { return }
            categories[id] = Self.categories[row.text(5)]
        }
        guard named.count >= least, categories.count == named.count, named.values.allSatisfy({ $0.page.range(of: #"^\d+/\d+$"#, options: .regularExpression) != nil }) else { throw Self.invalid }
        self.init(version: String(version), published: String(day), birds: named.reduce(into: [:]) { $0[$1.key] = Bird(name: $1.value.name, category: categories[$1.key] ?? "", page: $1.value.page) }, synonyms: synonyms)
    }

    private struct Row {
        let bytes: UnsafeBufferPointer<UInt8>, ends: [Int], start: Int
        func range(_ i: Int) -> Range<Int> { (i == 0 ? start : ends[i - 1] + 1)..<ends[i] }
        func text(_ i: Int) -> String { String(decoding: bytes[range(i)], as: UTF8.self) }
        func `is`(_ i: Int, _ word: StaticString) -> Bool {
            let r = range(i); return r.count == word.utf8CodeUnitCount && memcmp(bytes.baseAddress! + r.lowerBound, word.utf8Start, r.count) == 0
        }
        func number(_ i: Int) -> Int? { let r = range(i); guard !r.isEmpty, r.count < 12 else { return nil }; var n = 0; for k in r { let d = Int(bytes[k]) - 48; guard 0...9 ~= d else { return nil }; n = n * 10 + d }; return n }
    }
    /// Each line with at least this many columns, parted by tabs.
    private static func rows(_ file: [UInt8], columns: Int, _ body: (Row) -> Void) {
        file.withUnsafeBufferPointer { bytes in
            guard let base = bytes.baseAddress else { return }
            var start = 0, ends = [Int](); ends.reserveCapacity(columns)
            while start < bytes.count {
                let stop = memchr(base + start, 10, bytes.count - start).map { base.distance(to: $0.assumingMemoryBound(to: UInt8.self)) } ?? bytes.count
                ends.removeAll(keepingCapacity: true); var at = start
                while ends.count < columns, at <= stop {
                    let next = at < stop ? memchr(base + at, 9, stop - at).map { base.distance(to: $0.assumingMemoryBound(to: UInt8.self)) } ?? stop : stop
                    ends.append(next); at = next + 1
                }
                if ends.count == columns { body(Row(bytes: bytes, ends: ends, start: start)) }
                start = stop + 1
            }
        }
    }
}

/// The table as it is kept: every row a species of eBird's, or a bird of the Red List that eBird does not separate.
struct RedListTable: Codable, Equatable, Sendable {
    var version, published: String
    let source, license: String
    /// code, eBird's name, category, page, and the Red List's name where it is another; in `within` that of the species it is counted under.
    var own, within: [[String]]
    var none, others: [[String]]
    var also: [String: String]

    /// The same species as the archive has them now. A bird is found by its number, so a new name changes nothing; one the Red List did not
    /// assess by itself is taken up once it has it under eBird's name. A row the archive says nothing about stays as it was.
    func updated(with archive: RedListArchive) -> RedListTable {
        let numbers = Dictionary(archive.birds.map { ($1.name, $0) }, uniquingKeysWith: min)
        func number(_ row: [String]) -> Int? { row.count > 3 ? Int(row[3].prefix { $0 != "/" }) : nil }
        var taken = Set<Int>(), own: [[String]] = [], within: [[String]] = [], none: [[String]] = [], also = also
        func assessed(_ row: [String], _ n: Int) {
            guard let bird = archive.birds[n] else { return }
            taken.insert(n); own.append([row[0], row[1], bird.category, bird.page] + (bird.name == row[1] ? [] : [bird.name]))
            if bird.name != row[1] { also[bird.name] = row[0] }
        }
        func parent(_ names: [String]) -> Int? { let found = names.reduce(into: Set<Int>()) { $0.formUnion(archive.synonyms[$1] ?? []) }; return found.count == 1 ? found.first : nil }
        func counted(_ row: [String], _ n: Int) { if let bird = archive.birds[n] { within.append([row[0], row[1], bird.category, bird.page, bird.name]) } }
        var later: [[String]] = []
        for row in self.own { if let n = number(row), archive.birds[n] != nil { assessed(row, n) } else { later.append(row) } }
        for row in later {
            if let n = numbers[row[1]], !taken.contains(n) { assessed(row, n) }
            else if let n = parent([row[1]] + row.dropFirst(4)) { counted(row, n) }
            else { own.append(row) }
        }
        for row in self.within + self.none {
            if let n = numbers[row[1]], !taken.contains(n) { assessed(row, n) }
            else if let n = parent([row[1]]) ?? number(row), archive.birds[n] != nil { counted(row, n) }
            else if row.count > 4 { within.append(row) } else { none.append(Array(row.prefix(2))) }
        }
        let current = Set((own + within + none).map { $0[1] })
        let others = archive.birds.filter { !taken.contains($0.key) && !current.contains($0.value.name) }.map { [$0.value.name, $0.value.category, $0.value.page] }
        // A name that is a bird of its own again no longer leads to another.
        let separate = Set(others.map { $0[0] }); also = also.filter { !separate.contains($0.key) && !current.contains($0.key) }
        func sorted(_ rows: [[String]]) -> [[String]] { rows.sorted { $0[0] < $1[0] } }
        return RedListTable(version: archive.version, published: archive.published, source: source.replacingOccurrences(of: version, with: archive.version).replacingOccurrences(of: published, with: archive.published), license: license,
                            own: sorted(own), within: sorted(within), none: sorted(none), others: sorted(others), also: also)
    }
}
