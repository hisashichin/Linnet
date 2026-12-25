import Foundation

public struct TaxonomyReferenceManifest: Codable, Equatable, Sendable {
    public let provider: String
    public let version: String
    public let sha256: String
    public let sourceURL: URL
    public let citation: String
    public let retrievedOn: String?
    public init(version: String, sha256: String, sourceURL: URL, citation: String, retrievedOn: String? = nil) {
        self.provider = "ebird"; self.version = version; self.sha256 = sha256
        self.sourceURL = sourceURL; self.citation = citation; self.retrievedOn = retrievedOn
    }
}

public struct EBirdReferenceTaxon: Codable, Equatable, Sendable {
    public let code: String
    public let conceptID: String
    public let category: String
    public let scientificName: String
    public let englishName: String
    public let order: String
    public let family: String
    public let taxonomicOrder: String
    public let reportAs: String
}

/// An immutable, checksum-pinned local snapshot. Loading never contacts an external service.
public struct EBirdTaxonomyReference: Sendable {
    public let manifest: TaxonomyReferenceManifest
    public let taxa: [EBirdReferenceTaxon]
    let byCode: [String: EBirdReferenceTaxon]
    let byName: [String: [EBirdReferenceTaxon]]

    public init(csv: Data, manifest: TaxonomyReferenceManifest) throws {
        guard manifest.provider == "ebird", !manifest.version.isEmpty,
              manifest.sourceURL.scheme == "https", !manifest.citation.isEmpty,
              ImportCanonical.hash(csv) == manifest.sha256 else {
            throw ObservationImportError.invalid(L("分类表校验失败。"))
        }
        let table = try CSVReader.parse(csv)
        // Column names changed with the 2026 release. Its REPORT_AS is always filled; the sparse column keeps the older meaning.
        let layouts = [
            ["SPECIES_CODE": "SPECIES_CODE", "TAXON_CONCEPT_ID": "TAXON_CONCEPT_ID", "CATEGORY": "CATEGORY", "SCI_NAME": "SCI_NAME",
             "PRIMARY_COM_NAME": "PRIMARY_COM_NAME", "ORDER": "ORDER", "FAMILY": "FAMILY", "TAXON_ORDER": "TAXON_ORDER", "REPORT_AS": "REPORT_AS"],
            ["SPECIES_CODE": "SPECIES_CODE", "TAXON_CONCEPT_ID": "BIO_CONCEPT_CODE", "CATEGORY": "CATEGORY", "SCI_NAME": "SCI_NAME",
             "PRIMARY_COM_NAME": "PRIMARY_COM_NAME", "ORDER": "ORDER1", "FAMILY": "FAMILY", "TAXON_ORDER": "TAXON_ORDER", "REPORT_AS": "SPARSE_REPORT_AS"],
        ]
        let headers = table.headers.map { $0.uppercased() }
        guard Set(headers).count == headers.count, let columns = layouts.first(where: { $0.values.allSatisfy(headers.contains) }) else {
            throw ObservationImportError.invalid(L("此文件不是 eBird 分类表。"))
        }
        var taxa: [EBirdReferenceTaxon] = []; var codes = Set<String>()
        let categories: Set<String> = ["species", "issf", "slash", "spuh", "hybrid", "intergrade", "domestic", "form"]
        for row in table.rows {
            guard row.values.count == headers.count else { throw ObservationImportError.invalid(L("分类表的列数不一致。")) }
            let fields = Dictionary(uniqueKeysWithValues: zip(headers, row.values))
            func value(_ key: String) -> String { fields[columns[key]!]!.trimmingCharacters(in: .whitespacesAndNewlines) }
            let code = value("SPECIES_CODE"), name = value("SCI_NAME"), category = value("CATEGORY")
            guard !code.isEmpty, !name.isEmpty, codes.insert(code).inserted, categories.contains(category),
                  Double(value("TAXON_ORDER")).map({ $0.isFinite && $0 > 0 }) == true,
                  !value("TAXON_CONCEPT_ID").isEmpty else { throw ObservationImportError.invalid(L("分类表中有重复或无效的条目。")) }
            taxa.append(EBirdReferenceTaxon(code: code, conceptID: value("TAXON_CONCEPT_ID"), category: category,
                scientificName: name, englishName: value("PRIMARY_COM_NAME"), order: value("ORDER"),
                family: value("FAMILY"), taxonomicOrder: value("TAXON_ORDER"), reportAs: value("REPORT_AS")))
        }
        guard !taxa.isEmpty else { throw ObservationImportError.invalid(L("分类表为空。")) }
        self.manifest = manifest; self.taxa = taxa
        byCode = Dictionary(uniqueKeysWithValues: taxa.map { ($0.code, $0) })
        byName = Dictionary(grouping: taxa, by: { Self.nameKey($0.scientificName) })
    }

    /// Where eBird lists a name: a species, or a form, slash, hybrid or "sp." of its list; nil for one it does not know.
    func sequence(code: String?, scientificName: String) -> Double? {
        (code.flatMap { byCode[$0] } ?? byName[Self.nameKey(scientificName)]?.first).flatMap { Double($0.taxonomicOrder) }
    }

    public static func load(from directory: URL) throws -> Self {
        let manifest = try JSONDecoder().decode(TaxonomyReferenceManifest.self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
        return try Self(csv: Data(contentsOf: directory.appendingPathComponent("reference.csv")), manifest: manifest)
    }

    static func nameKey(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
