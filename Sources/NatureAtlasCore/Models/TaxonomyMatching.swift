import Foundation

public enum TaxonomyMatchDecision: String, Codable, Sendable { case automatic, unmatched, ambiguous, reviewRequired }

public struct TaxonomyMatchEvidence: Codable, Sendable, Identifiable {
    public var id: UUID { observationID }
    public let observationID: UUID
    public let observationRevision: Int64
    public let originalScientificName: String?
    public let originalCommonName: String?
    public let originalTaxonID: String?
    public let sourceTaxonomyVersion: String
    public let sourceTaxonomicOrder: String?
    public let sourceTaxonomyMetadata: [String: String]
    public var decision: TaxonomyMatchDecision
    public var reason: String
    public let candidates: [EBirdReferenceTaxon]
    public var existingTaxonID: UUID?
}

public struct TaxonomyMatchPlan: Codable, Sendable {
    public let id: UUID
    public let libraryID: UUID
    public let algorithmVersion: String
    public let createdAt: String
    public let reference: TaxonomyReferenceManifest
    public let skippedConfirmed: Int
    public var rows: [TaxonomyMatchEvidence]
    public var automaticCount: Int { rows.filter { $0.decision == .automatic }.count }
    public var unmatchedCount: Int { rows.filter { $0.decision == .unmatched }.count }
    public var ambiguousCount: Int { rows.filter { $0.decision == .ambiguous }.count }
    public var reviewCount: Int { rows.filter { $0.decision == .reviewRequired }.count }
    public var distinctAutomaticTaxa: Int { Set(rows.filter { $0.decision == .automatic }.compactMap { $0.candidates.first?.code }).count }
}

public struct TaxonomyAppliedRecord: Codable, Sendable {
    public let evidence: TaxonomyMatchEvidence
    public let taxonID: UUID
}

public struct TaxonomyMatchReceipt: Codable, Sendable {
    public let plan: TaxonomyMatchPlan
    public let createdTaxa: Int
    public let applied: [TaxonomyAppliedRecord]
    public let appliedAt: String
    public var wasAlreadyApplied = false
}

struct PreparedTaxonomyPlan: Sendable { let report: TaxonomyMatchPlan; let fingerprint: String; let references: [EBirdTaxonomyReference] }

struct TaxonomyMappingVerification: Codable {
    let reference: TaxonomyReferenceManifest
    let taxon: EBirdReferenceTaxon
    let algorithmVersion: String
    /// The name the source used when it differs from the species it is reported as, such as a subspecies group.
    var sourceName: String? = nil
    /// Official orders of the source name in every installed release that defines the same concept. Nil in older records.
    var sourceOrders: [String]? = nil

    func accepts(_ row: CSVObservationRow) -> Bool {
        guard let fields = row.observation,
              [taxon.scientificName, sourceName ?? taxon.scientificName].map(EBirdTaxonomyReference.nameKey)
                .contains(EBirdTaxonomyReference.nameKey(fields.originalScientificName ?? "")),
              row.taxonomyVersion.isEmpty || row.taxonomyVersion == reference.version || row.taxonomyVersion == "v" + reference.version else { return false }
        if let id = fields.originalTaxonID, sourceName == nil, id != taxon.code { return false }
        let orders = row.raw.filter { CSVReader.normalizeHeader($0.key) == "taxonomicorder" }.values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard orders.count <= 1 else { return false }
        // eBird renumbers every release, so an order says which release a row came from.
        let known = Set((sourceOrders ?? [taxon.taxonomicOrder]).compactMap(Double.init))
        if let order = orders.first {
            guard let number = Double(order), known.contains(number) else { return false }
            return true
        }
        return fields.originalTaxonID != nil && !row.taxonomyVersion.isEmpty
    }
}

extension EBirdTaxonomyReference {
    func match(_ observation: Observation) -> TaxonomyMatchEvidence {
        let f = observation.fields
        let raw = (try? JSONDecoder().decode([String: String].self, from: Data(f.rawPayload.utf8))) ?? [:]
        func value(_ key: String) -> String? {
            raw.sorted { $0.key < $1.key }.first { CSVReader.normalizeHeader($0.key) == key }?.value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let version = value("taxonomyversion") ?? "", ordinal = value("taxonomicorder")
        let name = Self.nameKey(f.originalScientificName ?? "")
        let found = f.originalTaxonID.map { byCode[$0].map { [$0] } ?? [] } ?? byName[name] ?? []
        let reportedAs = found.count == 1 && Self.nameKey(found[0].scientificName) == name ? countedSpecies(for: found[0]) : nil
        let candidates = reportedAs.map { [$0] } ?? found
        var result = TaxonomyMatchEvidence(observationID: observation.id, observationRevision: observation.metadata.revision,
            originalScientificName: f.originalScientificName, originalCommonName: f.originalCommonName,
            originalTaxonID: f.originalTaxonID, sourceTaxonomyVersion: version, sourceTaxonomicOrder: ordinal,
            sourceTaxonomyMetadata: raw.filter { ["taxonomyversion", "taxonomicorder"].contains(CSVReader.normalizeHeader($0.key)) },
            decision: .reviewRequired, reason: "missing_corroboration", candidates: candidates)
        if ["taxonomyversion", "taxonomicorder"].contains(where: { key in
            Set(raw.filter { CSVReader.normalizeHeader($0.key) == key }.values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }).count > 1
        }) { result.reason = "ambiguous_source_metadata"; return result }
        if !version.isEmpty && version != manifest.version && version != "v" + manifest.version { result.reason = "source_version_conflict"; return result }
        guard !candidates.isEmpty else {
            result.decision = .unmatched; result.reason = f.originalTaxonID == nil ? "name_not_found" : "source_id_not_found"; return result
        }
        guard candidates.count == 1 else { result.decision = .ambiguous; result.reason = "multiple_reference_candidates"; return result }
        let taxon = candidates[0]
        guard reportedAs != nil || Self.nameKey(taxon.scientificName) == name else { result.reason = "source_id_name_conflict"; return result }
        guard taxon.category == "species", taxon.scientificName.split(separator: " ").count == 2 else {
            result.reason = "not_species_level"; return result
        }
        // The order belongs to the name the row used, not to the species it is counted as.
        let listed = found[0]
        if let ordinal, !ordinal.isEmpty, Double(ordinal) != Double(listed.taxonomicOrder) { result.reason = "taxonomic_order_conflict"; return result }
        if f.originalTaxonID != nil && !version.isEmpty {
            result.decision = .automatic; result.reason = reportedAs == nil ? "exact_id_version_name" : "reported_as_species"
        } else if let ordinal, Double(ordinal) == Double(listed.taxonomicOrder) {
            result.decision = .automatic
            result.reason = reportedAs != nil ? "reported_as_species" : f.originalTaxonID == nil ? "exact_name_and_order" : "exact_id_name_and_order_unknown_version"
        }
        return result
    }

    /// Resolves a row whose order belongs to another installed release. Only an unchanged concept carries over by itself.
    func match(_ observation: Observation, others: [EBirdTaxonomyReference]) -> TaxonomyMatchEvidence {
        var result = match(observation)
        guard ["taxonomic_order_conflict", "name_not_found"].contains(result.reason), result.originalTaxonID == nil else { return result }
        let earlier = others.map { ($0, $0.match(observation)) }.filter { $0.1.decision == .automatic }
        guard !earlier.isEmpty else {
            if result.reason == "taxonomic_order_conflict" { result.reason = "release_not_installed" }
            return result
        }
        let concepts = Set(earlier.map { $0.1.candidates[0].conceptID })
        guard concepts.count == 1, let old = earlier.first?.1.candidates.first, let current = byCode[old.code],
              current.conceptID == old.conceptID, current.category == "species" else {
            result.decision = .reviewRequired; result.reason = "concept_changed_since_release"; return result
        }
        guard Self.nameKey(current.scientificName) == Self.nameKey(old.scientificName) else {
            result.decision = .reviewRequired; result.reason = "renamed_since_release"; return result
        }
        return TaxonomyMatchEvidence(observationID: result.observationID, observationRevision: result.observationRevision,
            originalScientificName: result.originalScientificName, originalCommonName: result.originalCommonName, originalTaxonID: nil,
            sourceTaxonomyVersion: result.sourceTaxonomyVersion, sourceTaxonomicOrder: result.sourceTaxonomicOrder,
            sourceTaxonomyMetadata: result.sourceTaxonomyMetadata, decision: .automatic, reason: "same_concept_in_other_release", candidates: [current])
    }

    /// Every official order of `name` across releases in which it stands for the same species concept.
    static func orders(of name: String, countedAs taxon: EBirdReferenceTaxon, in references: [EBirdTaxonomyReference]) -> [String] {
        references.compactMap { reference in
            guard let found = reference.byName[nameKey(name)], found.count == 1 else { return nil }
            let counted = reference.countedSpecies(for: found[0]) ?? found[0]
            return counted.code == taxon.code && counted.conceptID == taxon.conceptID ? found[0].taxonomicOrder : nil
        }
    }

    /// Subspecies groups count as their species. Domestic types do not, except the feral pigeon, which eBird counts as Rock Pigeon.
    func countedSpecies(for taxon: EBirdReferenceTaxon) -> EBirdReferenceTaxon? {
        guard taxon.category == "issf" || taxon.code == "rocpig1", let species = byCode[taxon.reportAs], species.category == "species" else { return nil }
        return species
    }
}
