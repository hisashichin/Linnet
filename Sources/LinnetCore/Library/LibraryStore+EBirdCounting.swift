import Foundation

/// Names on eBird's checklists that eBird itself counts as no species. They are kept with their records and listed, but
/// no one has to decide anything about them.
public enum EBirdUncountedName: String, Codable, Sendable, CaseIterable {
    /// "Anas sp.": not told to the species.
    case spuh
    /// "Corvus corone/macrorhynchos": one of two or more.
    case slash
    case hybrid
    /// Domestic types. The feral pigeon is the one eBird counts, as Rock Pigeon.
    case domestic
    /// A form not described yet, of no species in the list.
    case form
}

extension EBirdTaxonomyReference {
    /// Forms count as the species eBird reports them as: subspecies groups, intergrades between them, other named forms,
    /// and the feral pigeon. Domestic types do not.
    func countedSpecies(for taxon: EBirdReferenceTaxon) -> EBirdReferenceTaxon? {
        guard ["issf", "intergrade", "form"].contains(taxon.category) || taxon.code == "rocpig1",
              let species = byCode[taxon.reportAs], species.category == "species" else { return nil }
        return species
    }
    /// The one entry a checklist's name stands for; nil when the list has none or several.
    func entry(name: String, code: String? = nil) -> EBirdReferenceTaxon? {
        let found = code.map { byCode[$0].map { [$0] } ?? [] } ?? byName[Self.nameKey(name)] ?? []
        return found.count == 1 && Self.nameKey(found[0].scientificName) == Self.nameKey(name) ? found[0] : nil
    }
    /// Why eBird counts this entry as no species; nil for a species and for a form counted as one.
    func uncounted(_ taxon: EBirdReferenceTaxon) -> EBirdUncountedName? {
        countedSpecies(for: taxon) == nil ? EBirdUncountedName(rawValue: taxon.category) : nil
    }
    /// What the newest of these lists that knows the name says of it; for one that none knows (eBird drops hybrids and pairs
    /// from its list now and then), what the name itself says.
    static func uncounted(name: String, code: String? = nil, in newestFirst: [EBirdTaxonomyReference]) -> EBirdUncountedName? {
        for reference in newestFirst { if let entry = reference.entry(name: name, code: code) { return reference.uncounted(entry) } }
        return newestFirst.contains { $0.byName[nameKey(name)] != nil } ? nil : written(name)
    }
    /// "Anas sp.", "Corvus corone/macrorhynchos", "Anas acuta x crecca": never one species, whatever the list. A slash or a
    /// cross below the species ("Larus fuscus heuglini/barabensis", "Junco hyemalis hyemalis x oreganus") is a form of one.
    static func written(_ name: String) -> EBirdUncountedName? {
        let words = nameKey(name).split(separator: " ")
        guard words.count > 1 else { return nil }
        if words.last == "sp." { return .spuh }
        if words[1].contains("/"), words.count == 2 || words[1].split(separator: "/").last?.first?.isUppercase == true { return .slash }
        return words.count > 3 && words[2] == "x" ? .hybrid : nil
    }
}

/// A checklist's name and what eBird makes of it, for 名称待对照.
public struct EBirdCountedForm: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let scientificName: String
    public let commonName: String?
    /// The species it counts as.
    public let taxonID: UUID
    public let species: TaxonFields
}
public struct EBirdUncountedEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let scientificName: String
    public let commonName: String?
    public let kind: EBirdUncountedName
}

extension LibraryStore {
    func referencesNewestFirst() throws -> [EBirdTaxonomyReference] {
        try localEBirdReferences().sorted { $0.manifest.version.localizedStandardCompare($1.manifest.version) == .orderedDescending }
    }

    /// The waiting names eBird counts as no species, by mapping: nobody has to decide them, so they are not counted as waiting.
    func uncountedMappings(database db: SQLiteConnection) throws -> [UUID: EBirdUncountedName] {
        let rows = try db.query("SELECT id,original_scientific_name,source_taxon_id FROM taxon_source_mappings WHERE source='ebird' AND status='pending' AND deleted_at IS NULL")
        guard !rows.isEmpty else { return [:] }
        let references = try referencesNewestFirst()
        guard !references.isEmpty else { return [:] }
        var result: [UUID: EBirdUncountedName] = [:]
        for row in rows {
            result[try row.uuid("id")] = try EBirdTaxonomyReference.uncounted(name: row.string("original_scientific_name"), code: row.optionalString("source_taxon_id"), in: references)
        }
        return result
    }

    /// The names of a member's checklists that eBird's rules settled: forms counted as their species, and names counted as none.
    public func namesSettledByEBird(personID: UUID?) throws -> (counted: [EBirdCountedForm], uncounted: [EBirdUncountedEntry]) {
        let db = try connection()
        return try db.readTransaction {
            // The names on the member's checklists, read in one pass: asked of each mapping, 1,400 of them went through 30,000
            // records each.
            let names = try Set(db.query("SELECT DISTINCT o.original_scientific_name AS name FROM observations o JOIN observation_observers w ON w.observation_id=o.id AND w.deleted_at IS NULL WHERE o.deleted_at IS NULL AND o.source='ebird' AND o.original_scientific_name IS NOT NULL"
                + (personID == nil ? "" : " AND w.person_id=?"), personID.map { [.text($0.uuidString)] } ?? []).map { try $0.string("name") })
            // A name comes once for each release its checklists were exported with: listed once.
            var seen = Set<String>(), counted: [EBirdCountedForm] = [], uncounted: [EBirdUncountedEntry] = []
            for row in try db.query("SELECT m.*,v.value AS verification FROM taxon_source_mappings m JOIN library_metadata v ON v.key='taxonomy.mapping.v1.'||m.id WHERE m.source='ebird' AND m.status='confirmed' AND m.taxon_id IS NOT NULL AND m.deleted_at IS NULL AND v.value LIKE '%\"sourceName\"%' ORDER BY m.original_scientific_name") {
                let fields = try TaxonMappingFields(row: row)
                guard names.contains(fields.originalScientificName), let verified = try? JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data(row.string("verification").utf8)), verified.sourceName != nil,
                      let taxonID = fields.taxonID, seen.insert(EBirdTaxonomyReference.nameKey(fields.originalScientificName)).inserted,
                      let species = try? ArchiveRepository.record(TaxonFields.self, id: taxonID, in: db).fields else { continue }
                counted.append(EBirdCountedForm(id: try row.uuid("id"), scientificName: fields.originalScientificName, commonName: fields.originalCommonName, taxonID: taxonID, species: species))
            }
            let kinds = try uncountedMappings(database: db)
            if !kinds.isEmpty {
                for row in try db.query("SELECT m.* FROM taxon_source_mappings m WHERE m.source='ebird' AND m.status='pending' AND m.deleted_at IS NULL ORDER BY m.original_scientific_name") {
                    let id = try row.uuid("id"), fields = try TaxonMappingFields(row: row)
                    guard let kind = kinds[id], names.contains(fields.originalScientificName), seen.insert(EBirdTaxonomyReference.nameKey(fields.originalScientificName)).inserted else { continue }
                    uncounted.append(EBirdUncountedEntry(id: id, scientificName: fields.originalScientificName, commonName: fields.originalCommonName, kind: kind))
                }
            }
            return (counted, uncounted)
        }
    }

    private static let formsCheckedKey = "taxonomy.forms.checked"
    /// Counts every waiting record of a form (a subspecies group, an intergrade, the feral pigeon) as the species eBird counts it as,
    /// when the official list saved here says so exactly: the same check as 核对, for these names only. Returns the records settled.
    /// A look that settled nothing is not repeated until the records or the list change.
    @discardableResult
    public func countFormsAsSpecies() throws -> Int {
        guard !isImportingPhotos else { return 0 }
        let references = try referencesNewestFirst(), db = try connection()
        guard !references.isEmpty else { return 0 }
        let waiting = try db.query("SELECT original_scientific_name AS name,COUNT(*) AS n,MAX(updated_at) AS changed FROM observations WHERE source='ebird' AND deleted_at IS NULL AND identification_status!='confirmed' AND original_scientific_name IS NOT NULL GROUP BY original_scientific_name ORDER BY original_scientific_name")
            .map { (name: try $0.string("name"), mark: try "\($0.integer("n"))@" + $0.string("changed")) }
            .filter { item in references.contains { reference in reference.entry(name: item.name).map { reference.countedSpecies(for: $0) != nil } ?? false } }
        guard !waiting.isEmpty else { return 0 }
        let mark = ImportCanonical.hash((references.map(\.manifest.sha256) + waiting.map { $0.name + ":" + $0.mark }).joined(separator: "\n"))
        guard try db.query("SELECT value FROM library_metadata WHERE key=?", [.text(Self.formsCheckedKey)]).first?.string("value") != mark else { return 0 }
        let plan = try previewInstalledEBirdMatch(), settled = plan.rows.filter { $0.decision == .automatic && $0.isForm }.count
        if settled > 0 { _ = try applyEBirdTaxonomy(planID: plan.id, formsOnly: true) }
        else { try taxonomyMetadata(Self.formsCheckedKey, value: mark, database: db) }
        return settled
    }
}

extension TaxonomyMatchEvidence {
    /// The record's own name is a form of the species it is matched to.
    var isForm: Bool { candidates.first.map { EBirdTaxonomyReference.nameKey($0.scientificName) != EBirdTaxonomyReference.nameKey(originalScientificName ?? "") } ?? false }
}
