import Foundation

/// When eBird splits a species, its old code can become a slash ("Myophonus caeruleus/flavirostris") while one of the
/// new species keeps the old scientific name. The local species stays bound to the old code and is held for review,
/// because its old records could be either. Once every record of the local species names, in the newest installed
/// release, the one species that kept the name (an export numbered in that release, where eBird or the person settled
/// each record), the source has decided: the local species is bound to that species and the review is settled. The
/// species keeps its identity, so its life-list number stays. Photos the person identified are never decided this way.
extension LibraryStore {
    static let reviewSettledPrefix = "taxonomy.review.settled."
    /// A review that still holds its species back: blocking and not settled by its source. For `taxonomy_reviews`
    /// read without an alias.
    static let reviewBlocks = "blocks_identity=1 AND NOT EXISTS (SELECT 1 FROM library_metadata s WHERE s.key='" + reviewSettledPrefix + "'||taxonomy_reviews.id)"

    struct SettledSplit: Codable, Equatable {
        let reviewID: String
        let taxonID: UUID
        let fromCode: String
        let toCode: String
        let version: String
        let observationIDs: [UUID]
        let settledAt: String
    }

    /// Settles what the records' own source has decided, for a library opened with reviews from before this rule.
    @discardableResult
    public func settleSplitsNamedBySource() throws -> Int {
        let db = try connection()
        return try db.transaction { try settleSplitsNamedBySource(database: db) }
    }

    /// Settles every review the records' own source has decided; returns how many reviews were settled.
    @discardableResult
    func settleSplitsNamedBySource(database db: SQLiteConnection) throws -> Int {
        let references = try localEBirdReferences()
        guard let latest = references.max(by: { $0.manifest.version.compare($1.manifest.version, options: .numeric) == .orderedAscending }) else { return 0 }
        let reviews = try db.query("SELECT id,taxon_id,external_id FROM taxonomy_reviews WHERE provider='ebird' AND taxon_id IS NOT NULL AND " + Self.reviewBlocks + " ORDER BY created_at")
        let byTaxon = try Dictionary(grouping: reviews, by: { try $0.uuid("taxon_id") })
        var settled = 0
        for taxonID in byTaxon.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            let held = byTaxon[taxonID]!
            let taxon = try ArchiveRepository.record(TaxonFields.self, id: taxonID, in: db)
            guard taxon.metadata.deletedAt == nil, taxon.fields.rank == .species, taxon.fields.status == .accepted,
                  !LifeDexEvidenceQuery.isTestLabel(taxon.fields.classificationSource) else { continue }
            let name = EBirdTaxonomyReference.nameKey(taxon.fields.scientificName)
            // The one species of the newest release that kept the name, and not the code the review is about.
            let named = (latest.byName[name] ?? []).filter { $0.category == "species" }
            guard named.count == 1, let species = named.first, species.scientificName.split(separator: " ").count == 2,
                  try !held.contains(where: { try $0.string("external_id") == species.code }) else { continue }
            // No other local species is already that species, and no other local species has the same name.
            let boundElsewhere = try db.query("SELECT taxon_id FROM taxonomy_bindings WHERE provider='ebird' AND external_id=? AND taxon_id!=? LIMIT 1", [.text(species.code), .text(taxonID.uuidString)])
            let sameName = try db.query("SELECT id FROM taxa WHERE scientific_name=? AND id!=? AND deleted_at IS NULL LIMIT 1", [.text(taxon.fields.scientificName), .text(taxonID.uuidString)])
            guard boundElsewhere.isEmpty, sameName.isEmpty else { continue }
            // Photos identified in the app say nothing about which species of the split they show.
            guard try db.query("SELECT id FROM photo_taxa WHERE taxon_id=? AND deleted_at IS NULL LIMIT 1", [.text(taxonID.uuidString)]).isEmpty else { continue }
            let observations = try db.query("SELECT * FROM observations WHERE taxon_id=? AND deleted_at IS NULL ORDER BY id", [.text(taxonID.uuidString)])
                .map { try ArchiveRepository.decode(ObservationFields.self, $0) }
            guard !observations.isEmpty, observations.allSatisfy({ observation in
                guard observation.fields.source == .ebird else { return false }
                let match = latest.match(observation)
                return match.decision == .automatic && match.candidates.count == 1 && match.candidates[0].code == species.code
            }) else { continue }

            let record = Self.referenceRecord(species, in: latest)
            try cacheTaxonomyRecord(record)
            try bindScientificIdentity(record, taxonID: taxonID, database: db)
            // The name now recognizes rows of the releases in which it stands for the new species only.
            let prefix = "taxonomy.mapping.v1."
            for row in try db.query("SELECT m.original_scientific_name,v.key,v.value FROM taxon_source_mappings m JOIN library_metadata v ON v.key=?||m.id WHERE m.taxon_id=? AND m.source='ebird' AND m.status='confirmed' AND m.deleted_at IS NULL", [.text(prefix), .text(taxonID.uuidString)]) {
                let old = try JSONDecoder().decode(TaxonomyMappingVerification.self, from: Data(row.string("value").utf8))
                let orders = EBirdTaxonomyReference.orders(of: try row.string("original_scientific_name"), countedAs: species, in: references)
                let verification = TaxonomyMappingVerification(reference: latest.manifest, taxon: species, algorithmVersion: old.algorithmVersion,
                                                               sourceName: old.sourceName, sourceOrders: orders.isEmpty ? [species.taxonomicOrder] : orders)
                try db.execute("UPDATE library_metadata SET value=? WHERE key=?", [.text(String(decoding: JSONEncoder().encode(verification), as: UTF8.self)), .text(row.string("key"))])
            }
            let now = RecordTimestamp.encode(Date())
            for review in held {
                let id = try review.string("id")
                let note = SettledSplit(reviewID: id, taxonID: taxonID, fromCode: try review.string("external_id"), toCode: species.code,
                                        version: latest.manifest.version, observationIDs: observations.map(\.id), settledAt: now)
                try taxonomyMetadata(Self.reviewSettledPrefix + id, value: try ImportCanonical.json(note), database: db)
                settled += 1
            }
        }
        return settled
    }

    /// A species of an installed release as a scientific record, as a release update reads it.
    static func referenceRecord(_ item: EBirdReferenceTaxon, in reference: EBirdTaxonomyReference) -> TaxonomyRemoteRecord {
        var lineage = TaxonomicLineage(); lineage.kingdom = "Animalia"; lineage.phylum = "Chordata"; lineage.className = "Aves"
        lineage.orderName = item.order; lineage.family = item.family.components(separatedBy: " (")[0]
        let parts = item.scientificName.split(separator: " ")
        lineage.genus = parts.first.map(String.init); lineage.speciesEpithet = parts.count == 2 ? String(parts[1]) : nil
        let evidence = (try? ImportCanonical.json(["referenceSHA256": reference.manifest.sha256, "referenceURL": reference.manifest.sourceURL.absoluteString,
            "speciesCode": item.code, "conceptID": item.conceptID, "scientificName": item.scientificName, "category": item.category])) ?? "{}"
        return TaxonomyRemoteRecord(provider: .ebird, externalID: item.code, version: reference.manifest.version, conceptID: item.conceptID,
            scientificName: item.scientificName, rank: item.category, status: "accepted", lineage: lineage,
            names: [TaxonomyVernacularName(language: "en", name: item.englishName)], sourceURL: reference.manifest.sourceURL,
            license: "Cornell Lab / eBird official reference; citation: " + reference.manifest.citation, evidenceJSON: evidence)
    }
}
